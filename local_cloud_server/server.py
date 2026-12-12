#!/usr/bin/env python3
"""
LaundryExpress POS Production Cloud Server (Render.com + Neon.tech Serverless PostgreSQL & Local SQLite).
Company: JB Technologies LLC
Product: LaundryExpress POS SaaS Platform

Features:
- Native Neon.tech PostgreSQL support via DATABASE_URL (psycopg v3) with serverless wake-up resilience,
  plus automatic local SQLite fallback when DATABASE_URL is unset.
- Stateless HMAC-SHA256 Bearer tokens (survives Render free-tier container sleep/wake seamlessly).
- Password-protected JB Technologies Web Admin Console (/admin) via ADMIN_EMAIL & ADMIN_PASSWORD.
- Multi-tenant Shop Registration & Login (/api/v1/auth/register-shop, /api/v1/auth/login).
- Two-way Offline/Online Sync (/api/v1/sync/push, /api/v1/sync/pull) with idempotency & conflict resolution.
- Subscription lifecycle enforcement (14-day trial, monthly/annual plans, 7-day grace period, expired Read-Only mode).
- Official Meta WhatsApp Cloud API dispatch + webhook status updates (submitted -> delivered).
- Exposes both `wsgi_app` (for Gunicorn on Render.com) and standalone HTTP server (for local Windows testing).
"""

from __future__ import annotations
import base64
import hashlib
import hmac
import html as html_lib
import json
import os
import secrets
import sqlite3
import struct
import threading
import time
import urllib.error
import urllib.request
import zlib
from contextlib import contextmanager
from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any, Iterator
from urllib.parse import parse_qs, unquote, urlencode, urlparse

try:
    import psycopg
    from psycopg.rows import dict_row
except ImportError:
    psycopg = None
    dict_row = None

ROOT_DIR = Path(__file__).resolve().parent.parent
LOCAL_SQLITE_PATH = Path(__file__).resolve().parent / "jb_cloud.sqlite"
APK_ASSET_HTML = ROOT_DIR / "android_apk_build" / "assets" / "jblaundry.html"
FINAL_APK_PATH = ROOT_DIR / "dist" / "JBLaundry.apk"
FINAL_IPA_PATH = ROOT_DIR / "dist" / "LaundryExpressPOS.ipa"
APP_RELEASE_JSON_PATH = ROOT_DIR / "app_release.json"

_ICON_PNG_CACHE: dict[int, bytes] = {}


def generate_app_icon_png(size: int = 180) -> bytes:
    """Generate a crisp 24-bit opaque RGB PNG icon (Apple iOS Home Screen & App Store compliant)."""
    dim = max(32, min(1024, int(size)))
    if dim in _ICON_PNG_CACHE:
        return _ICON_PNG_CACHE[dim]

    rows = bytearray()
    inv = 1.0 / float(dim)
    for y in range(dim):
        rows.append(0)  # PNG filter type 0
        ny = (y + 0.5) * inv
        bg_r = int(3 + (2 - 3) * ny)
        bg_g = int(105 + (132 - 105) * ny)
        bg_b = int(161 + (199 - 161) * ny)

        for x in range(dim):
            nx = (x + 0.5) * inv
            r, g, b = bg_r, bg_g, bg_b

            # White washing-machine body with rounded corners
            in_box = False
            bx0, bx1, by0, by1, rad = 0.20, 0.80, 0.15, 0.85, 0.08
            if bx0 <= nx <= bx1 and by0 <= ny <= by1:
                cx_clamped = min(max(nx, bx0 + rad), bx1 - rad)
                cy_clamped = min(max(ny, by0 + rad), by1 - rad)
                if (nx - cx_clamped) ** 2 + (ny - cy_clamped) ** 2 <= rad * rad:
                    in_box = True

            if in_box:
                r, g, b = 255, 255, 255
                # Top washer control panel divider
                if 0.275 <= ny <= 0.292 and 0.24 <= nx <= 0.76:
                    r, g, b = 226, 232, 240
                # Status LED dot (green) & dial (sky blue)
                elif (nx - 0.68) ** 2 + (ny - 0.22) ** 2 <= 0.026 ** 2:
                    r, g, b = 22, 163, 74
                elif (nx - 0.58) ** 2 + (ny - 0.22) ** 2 <= 0.022 ** 2:
                    r, g, b = 2, 132, 199
                elif 0.26 <= nx <= 0.42 and 0.205 <= ny <= 0.235:
                    r, g, b = 148, 163, 184
                else:
                    # Circular drum outer ring & inner water wave
                    dx = nx - 0.50
                    dy = ny - 0.56
                    d2 = dx * dx + dy * dy
                    if d2 <= 0.215 ** 2:
                        if d2 >= 0.172 ** 2:
                            r, g, b = 3, 105, 161
                        else:
                            # Inner drum: sky water wave below sinusoidal curve
                            wave_y = 0.565 + 0.032 * (1.0 if dx >= 0 else -1.0) * (1.0 - abs(abs(dx) / 0.17 - 0.5) * 2.0)
                            if ny >= wave_y:
                                r, g, b = 14, 165, 233
                            else:
                                r, g, b = 224, 242, 254

            rows.extend((r, g, b))

    def png_chunk(tag: bytes, payload: bytes) -> bytes:
        crc = zlib.crc32(tag + payload) & 0xFFFFFFFF
        return struct.pack("!I", len(payload)) + tag + payload + struct.pack("!I", crc)

    ihdr = struct.pack("!IIBBBBB", dim, dim, 8, 2, 0, 0, 0)  # 8-bit RGB (opaque)
    idat = zlib.compress(bytes(rows), level=6)
    png_bytes = b"\x89PNG\r\n\x1a\n" + png_chunk(b"IHDR", ihdr) + png_chunk(b"IDAT", idat) + png_chunk(b"IEND", b"")
    _ICON_PNG_CACHE[dim] = png_bytes
    return png_bytes


IOS_SERVICE_WORKER_JS = """const CACHE_NAME = 'laundryexpress-ios-v1';
const APP_SHELL = ['/ios', '/pos', '/manifest.webmanifest', '/apple-touch-icon.png', '/icon-192.png', '/icon-512.png'];

self.addEventListener('install', (event) => {
  self.skipWaiting();
  event.waitUntil(
    caches.open(CACHE_NAME).then((cache) => cache.addAll(APP_SHELL)).catch(() => {})
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches.keys().then((keys) =>
      Promise.all(keys.filter((k) => k !== CACHE_NAME).map((k) => caches.delete(k)))
    ).then(() => self.clients.claim())
  );
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const url = new URL(req.url);
  if (url.pathname.startsWith('/api/')) return;

  const isHtmlShell = url.pathname === '/ios' || url.pathname === '/ios/' || url.pathname === '/pos';
  const netReq = isHtmlShell ? new Request(req, { cache: 'no-store' }) : req;

  event.respondWith(
    fetch(netReq)
      .then((res) => {
        if (res && res.status === 200 && url.origin === self.location.origin) {
          const copy = res.clone();
          caches.open(CACHE_NAME).then((cache) => cache.put(req, copy)).catch(() => {});
        }
        return res;
      })
      .catch(() =>
        caches.match(req).then((cached) => cached || caches.match('/ios') || caches.match('/pos'))
      )
  );
});
"""

DATABASE_URL = os.environ.get("DATABASE_URL", "").strip()
IS_POSTGRES = DATABASE_URL.startswith(("postgres://", "postgresql://"))

ADMIN_EMAIL = os.environ.get("ADMIN_EMAIL", "admin@jbtechnologies.com").strip().lower()
ADMIN_PASSWORD = os.environ.get("ADMIN_PASSWORD", "JBAdmin@2026!").strip()
APP_SECRET_KEY = os.environ.get("APP_SECRET_KEY", "jb-laundry-dev-secret-change-in-render").encode("utf-8")
FREE_TRIAL_DAYS = int(os.environ.get("SUBSCRIPTION_FREE_TRIAL_DAYS", "14"))
GRACE_PERIOD_DAYS = int(os.environ.get("SUBSCRIPTION_GRACE_PERIOD_DAYS", "7"))

SQLITE_LOCK = threading.Lock()
STAGE_RANK = {"received": 1, "processing": 2, "washing": 3, "ironing": 4, "ready": 5, "delivered": 6}


def utc_now() -> datetime:
    return datetime.now(timezone.utc)


def utc_now_iso() -> str:
    return utc_now().strftime("%Y-%m-%dT%H:%M:%SZ")


def normalize_pg_url(url: str) -> str:
    if url.startswith("postgres://"):
        url = "postgresql://" + url[len("postgres://"):]
    if "neon.tech" in url and "sslmode=" not in url:
        sep = "&" if "?" in url else "?"
        url = f"{url}{sep}sslmode=require"
    return url


def hash_password(password: str, salt: str | None = None) -> str:
    s = salt or secrets.token_hex(16)
    dk = hashlib.pbkdf2_hmac("sha256", password.encode("utf-8"), s.encode("utf-8"), 120_000)
    return f"pbkdf2${s}${dk.hex()}"


def verify_password(password: str, stored: str) -> bool:
    try:
        _, salt, expected_hex = stored.split("$", 2)
        candidate = hash_password(password, salt)
        return hmac.compare_digest(candidate, stored)
    except Exception:
        return False


def create_token(payload: dict[str, Any], ttl_seconds: int = 86400 * 30) -> str:
    body = dict(payload)
    body["exp"] = int(time.time()) + ttl_seconds
    raw = base64.urlsafe_b64encode(json.dumps(body, separators=(",", ":")).encode("utf-8")).decode("ascii").rstrip("=")
    sig = hmac.new(APP_SECRET_KEY, raw.encode("ascii"), hashlib.sha256).hexdigest()
    return f"{raw}.{sig}"


def verify_token(token: str) -> dict[str, Any] | None:
    if not token or "." not in token:
        return None
    raw, sig = token.rsplit(".", 1)
    expected = hmac.new(APP_SECRET_KEY, raw.encode("ascii"), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(sig, expected):
        return None
    padding = "=" * (-len(raw) % 4)
    try:
        data = json.loads(base64.urlsafe_b64decode(raw + padding).decode("utf-8"))
        if int(data.get("exp", 0)) < int(time.time()):
            return None
        return data
    except Exception:
        return None


class DbSession:
    def __init__(self, conn: Any, is_pg: bool) -> None:
        self.conn = conn
        self.is_pg = is_pg

    def _sql(self, sql: str) -> str:
        return sql.replace("?", "%s") if self.is_pg else sql

    def execute(self, sql: str, params: tuple[Any, ...] = ()) -> Any:
        return self.conn.execute(self._sql(sql), params)

    def fetchone(self, sql: str, params: tuple[Any, ...] = ()) -> dict[str, Any] | None:
        cur = self.execute(sql, params)
        row = cur.fetchone()
        return dict(row) if row is not None else None

    def fetchall(self, sql: str, params: tuple[Any, ...] = ()) -> list[dict[str, Any]]:
        cur = self.execute(sql, params)
        return [dict(r) for r in cur.fetchall()]


@contextmanager
def db_session() -> Iterator[DbSession]:
    if IS_POSTGRES:
        if psycopg is None:
            raise RuntimeError("psycopg is required when DATABASE_URL is set. Run: pip install psycopg[binary]")
        pg_url = normalize_pg_url(DATABASE_URL)
        try:
            conn = psycopg.connect(pg_url, row_factory=dict_row, connect_timeout=30)
        except Exception:
            time.sleep(1.2)
            conn = psycopg.connect(pg_url, row_factory=dict_row, connect_timeout=30)
        try:
            yield DbSession(conn, True)
            conn.commit()
        except Exception:
            conn.rollback()
            raise
        finally:
            conn.close()
    else:
        with SQLITE_LOCK:
            conn = sqlite3.connect(str(LOCAL_SQLITE_PATH), check_same_thread=False)
            conn.row_factory = sqlite3.Row
            conn.execute("PRAGMA journal_mode=WAL;")
            conn.execute("PRAGMA foreign_keys=ON;")
            try:
                yield DbSession(conn, False)
                conn.commit()
            except Exception:
                conn.rollback()
                raise
            finally:
                conn.close()


def init_db() -> None:
    pk_auto = "BIGSERIAL PRIMARY KEY" if IS_POSTGRES else "INTEGER PRIMARY KEY AUTOINCREMENT"
    statements = [
        """
        CREATE TABLE IF NOT EXISTS plans (
            code TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            monthly_omr REAL NOT NULL,
            annual_omr REAL NOT NULL,
            monthly_php REAL NOT NULL,
            annual_php REAL NOT NULL,
            max_employees INTEGER NOT NULL,
            whatsapp_quota INTEGER NOT NULL,
            sms_quota INTEGER NOT NULL
        )
        """,
        f"""
        CREATE TABLE IF NOT EXISTS shops (
            id {pk_auto},
            phone TEXT NOT NULL UNIQUE,
            name TEXT NOT NULL,
            owner_name TEXT NOT NULL,
            prefix TEXT NOT NULL DEFAULT 'JB',
            next_seq INTEGER NOT NULL DEFAULT 1001,
            currency TEXT NOT NULL DEFAULT 'PHP',
            decimals INTEGER NOT NULL DEFAULT 2,
            vat_enabled INTEGER NOT NULL DEFAULT 0,
            vat_rate REAL NOT NULL DEFAULT 12.0,
            is_active INTEGER NOT NULL DEFAULT 1,
            plan_code TEXT NOT NULL DEFAULT 'starter',
            billing_cycle TEXT NOT NULL DEFAULT 'trial',
            subscription_status TEXT NOT NULL DEFAULT 'trialing',
            expires_at TEXT NOT NULL,
            grace_ends_at TEXT NOT NULL,
            whatsapp_enabled INTEGER NOT NULL DEFAULT 1,
            wa_phone_number_id TEXT,
            wa_access_token TEXT,
            sms_api_key TEXT,
            created_at TEXT NOT NULL
        )
        """,
        f"""
        CREATE TABLE IF NOT EXISTS shop_users (
            id {pk_auto},
            shop_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            mobile TEXT NOT NULL,
            password_hash TEXT NOT NULL,
            role TEXT NOT NULL DEFAULT 'owner',
            is_active INTEGER NOT NULL DEFAULT 1,
            created_at TEXT NOT NULL,
            UNIQUE (shop_id, mobile)
        )
        """,
        f"""
        CREATE TABLE IF NOT EXISTS subscription_payments (
            id {pk_auto},
            shop_id INTEGER NOT NULL,
            plan_code TEXT NOT NULL,
            billing_cycle TEXT NOT NULL,
            currency TEXT NOT NULL,
            amount REAL NOT NULL,
            reference TEXT NOT NULL,
            paid_at TEXT NOT NULL
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS customers (
            id TEXT NOT NULL,
            shop_id INTEGER NOT NULL,
            name TEXT NOT NULL,
            mobile TEXT NOT NULL,
            address TEXT,
            wa_opt_in INTEGER NOT NULL DEFAULT 1,
            registered_at TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            PRIMARY KEY (shop_id, id)
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS orders (
            id TEXT NOT NULL,
            shop_id INTEGER NOT NULL,
            order_number TEXT NOT NULL,
            invoice_number TEXT NOT NULL,
            customer_id TEXT,
            customer_name TEXT NOT NULL,
            customer_mobile TEXT,
            items_json TEXT NOT NULL,
            garments INTEGER NOT NULL,
            subtotal REAL NOT NULL,
            discount_amount REAL NOT NULL,
            vat_amount REAL NOT NULL,
            total_amount REAL NOT NULL,
            amount_paid REAL NOT NULL,
            balance_due REAL NOT NULL,
            payment_status TEXT NOT NULL,
            stage TEXT NOT NULL,
            notes TEXT,
            ordered_at TEXT NOT NULL,
            expected_date TEXT NOT NULL,
            updated_at TEXT NOT NULL,
            PRIMARY KEY (shop_id, id)
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS payments (
            id TEXT NOT NULL,
            shop_id INTEGER NOT NULL,
            order_id TEXT NOT NULL,
            type TEXT NOT NULL,
            method TEXT NOT NULL,
            amount REAL NOT NULL,
            paid_at TEXT NOT NULL,
            PRIMARY KEY (shop_id, id)
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS notifications (
            id TEXT PRIMARY KEY,
            shop_id INTEGER NOT NULL,
            order_number TEXT NOT NULL,
            mobile TEXT NOT NULL,
            channel TEXT NOT NULL,
            event_type TEXT NOT NULL,
            message TEXT NOT NULL,
            status TEXT NOT NULL,
            external_id TEXT,
            created_at TEXT NOT NULL
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS sync_ops (
            shop_id INTEGER NOT NULL,
            operation_uuid TEXT NOT NULL,
            processed_at TEXT NOT NULL,
            PRIMARY KEY (shop_id, operation_uuid)
        )
        """,
        f"""
        CREATE TABLE IF NOT EXISTS support_tickets (
            id {pk_auto},
            shop_id INTEGER NOT NULL,
            subject TEXT NOT NULL,
            category TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT 'open',
            owner_consent_granted INTEGER NOT NULL DEFAULT 0,
            created_at TEXT NOT NULL
        )
        """,
        f"""
        CREATE TABLE IF NOT EXISTS audit_logs (
            id {pk_auto},
            shop_id INTEGER,
            actor TEXT NOT NULL,
            action TEXT NOT NULL,
            details TEXT,
            created_at TEXT NOT NULL
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS app_releases (
            id INTEGER PRIMARY KEY,
            version_code INTEGER NOT NULL,
            version_name TEXT NOT NULL,
            release_notes TEXT NOT NULL,
            force_update INTEGER NOT NULL DEFAULT 0,
            updated_at TEXT NOT NULL
        )
        """,
        """
        CREATE TABLE IF NOT EXISTS active_sessions (
            session_id TEXT PRIMARY KEY,
            shop_id INTEGER NOT NULL,
            user_id INTEGER NOT NULL,
            role TEXT NOT NULL,
            device_id TEXT NOT NULL,
            user_name TEXT NOT NULL,
            mobile TEXT NOT NULL,
            last_seen_at TEXT NOT NULL,
            created_at TEXT NOT NULL
        )
        """,
    ]

    with db_session() as db:
        if IS_POSTGRES:
            # Serialize schema DDL across concurrent Gunicorn workers to prevent 'tuple concurrently updated'
            db.execute("SELECT pg_advisory_xact_lock(78451209)")
        for stmt in statements:
            db.execute(stmt)

        # Backwards-compatible column migrations for both PostgreSQL and SQLite
        if IS_POSTGRES:
            db.execute("ALTER TABLE shops ADD COLUMN IF NOT EXISTS app_label TEXT")
            db.execute("ALTER TABLE shops ADD COLUMN IF NOT EXISTS owner_mobile TEXT")
            db.execute("ALTER TABLE shops ADD COLUMN IF NOT EXISTS parent_shop_id INTEGER")
            db.execute("ALTER TABLE shops ADD COLUMN IF NOT EXISTS address TEXT")
            db.execute("ALTER TABLE shops ADD COLUMN IF NOT EXISTS contact_phone TEXT")
            db.execute("ALTER TABLE shops ADD COLUMN IF NOT EXISTS vat_reg TEXT")
            db.execute("ALTER TABLE shops ADD COLUMN IF NOT EXISTS vat_enabled INTEGER NOT NULL DEFAULT 0")
            db.execute("ALTER TABLE shops ADD COLUMN IF NOT EXISTS catalog_json TEXT")
            db.execute("ALTER TABLE shop_users ADD COLUMN IF NOT EXISTS permissions_json TEXT")
            db.execute("ALTER TABLE orders ADD COLUMN IF NOT EXISTS voided INTEGER NOT NULL DEFAULT 0")
            db.execute("ALTER TABLE orders ADD COLUMN IF NOT EXISTS void_reason TEXT")
            db.execute("ALTER TABLE orders ADD COLUMN IF NOT EXISTS voided_at TEXT")
            db.execute("ALTER TABLE orders ADD COLUMN IF NOT EXISTS voided_by TEXT")
            db.execute("ALTER TABLE orders ADD COLUMN IF NOT EXISTS edit_log_json TEXT")
            db.execute("ALTER TABLE orders ADD COLUMN IF NOT EXISTS created_by TEXT")
            db.execute("ALTER TABLE orders ADD COLUMN IF NOT EXISTS created_by_role TEXT")
            db.execute("ALTER TABLE orders ADD COLUMN IF NOT EXISTS payment_method TEXT")
            db.execute("ALTER TABLE payments ADD COLUMN IF NOT EXISTS collected_by TEXT")
            db.execute("ALTER TABLE payments ADD COLUMN IF NOT EXISTS collected_by_role TEXT")
        else:
            cols = {r["name"] for r in db.fetchall("PRAGMA table_info(shops)")}
            if "grace_ends_at" not in cols:
                db.execute("ALTER TABLE shops ADD COLUMN grace_ends_at TEXT NOT NULL DEFAULT '2027-01-15'")
            if "app_label" not in cols:
                db.execute("ALTER TABLE shops ADD COLUMN app_label TEXT")
            if "owner_mobile" not in cols:
                db.execute("ALTER TABLE shops ADD COLUMN owner_mobile TEXT")
            if "parent_shop_id" not in cols:
                db.execute("ALTER TABLE shops ADD COLUMN parent_shop_id INTEGER")
            if "address" not in cols:
                db.execute("ALTER TABLE shops ADD COLUMN address TEXT")
            if "contact_phone" not in cols:
                db.execute("ALTER TABLE shops ADD COLUMN contact_phone TEXT")
            if "vat_reg" not in cols:
                db.execute("ALTER TABLE shops ADD COLUMN vat_reg TEXT")
            if "vat_enabled" not in cols:
                db.execute("ALTER TABLE shops ADD COLUMN vat_enabled INTEGER NOT NULL DEFAULT 0")
            if "catalog_json" not in cols:
                db.execute("ALTER TABLE shops ADD COLUMN catalog_json TEXT")
            u_cols = {r["name"] for r in db.fetchall("PRAGMA table_info(shop_users)")}
            if "permissions_json" not in u_cols:
                db.execute("ALTER TABLE shop_users ADD COLUMN permissions_json TEXT")
            o_cols = {r["name"] for r in db.fetchall("PRAGMA table_info(orders)")}
            if "voided" not in o_cols:
                db.execute("ALTER TABLE orders ADD COLUMN voided INTEGER NOT NULL DEFAULT 0")
            if "void_reason" not in o_cols:
                db.execute("ALTER TABLE orders ADD COLUMN void_reason TEXT")
            if "voided_at" not in o_cols:
                db.execute("ALTER TABLE orders ADD COLUMN voided_at TEXT")
            if "voided_by" not in o_cols:
                db.execute("ALTER TABLE orders ADD COLUMN voided_by TEXT")
            if "edit_log_json" not in o_cols:
                db.execute("ALTER TABLE orders ADD COLUMN edit_log_json TEXT")
            if "created_by" not in o_cols:
                db.execute("ALTER TABLE orders ADD COLUMN created_by TEXT")
            if "created_by_role" not in o_cols:
                db.execute("ALTER TABLE orders ADD COLUMN created_by_role TEXT")
            if "payment_method" not in o_cols:
                db.execute("ALTER TABLE orders ADD COLUMN payment_method TEXT")
            p_cols = {r["name"] for r in db.fetchall("PRAGMA table_info(payments)")}
            if "collected_by" not in p_cols:
                db.execute("ALTER TABLE payments ADD COLUMN collected_by TEXT")
            if "collected_by_role" not in p_cols:
                db.execute("ALTER TABLE payments ADD COLUMN collected_by_role TEXT")
        db.execute("UPDATE shops SET app_label = name WHERE app_label IS NULL OR app_label = ''")
        db.execute("UPDATE shops SET owner_mobile = phone WHERE owner_mobile IS NULL OR owner_mobile = ''")

        # Auto-backfill clean owner_mobile & parent_shop_id so additional stores under the same owner nest under their Main Store
        all_existing_shops = db.fetchall("SELECT id, phone, owner_mobile, parent_shop_id FROM shops ORDER BY id ASC")
        first_main_by_owner: dict[str, int] = {}
        for sh in all_existing_shops:
            om_key = (sh.get("owner_mobile") or sh["phone"] or "").split("#", 1)[0].strip()
            sid_val = int(sh["id"])
            if sh.get("owner_mobile") != om_key and om_key:
                db.execute("UPDATE shops SET owner_mobile = ? WHERE id = ?", (om_key, sid_val))
            norm_list = mobile_variants(om_key)
            matched_main_id = None
            for nv in norm_list:
                if nv in first_main_by_owner:
                    matched_main_id = first_main_by_owner[nv]
                    break
            if matched_main_id is None:
                for nv in (norm_list or [om_key]):
                    first_main_by_owner[nv] = sid_val
            elif sh.get("parent_shop_id") is None:
                db.execute("UPDATE shops SET parent_shop_id = ? WHERE id = ?", (matched_main_id, sid_val))

        db.execute(
            """INSERT INTO plans (code, name, monthly_omr, annual_omr, monthly_php, annual_php, max_employees, whatsapp_quota, sms_quota)
               VALUES ('trial', '14-Day Trial (Testing)', 0.000, 0.000, 0.00, 0.00, 2, 50, 50)
               ON CONFLICT (code) DO NOTHING"""
        )
        db.execute(
            """INSERT INTO plans (code, name, monthly_omr, annual_omr, monthly_php, annual_php, max_employees, whatsapp_quota, sms_quota)
               VALUES ('starter', 'Starter Plan', 5.000, 50.000, 699.00, 6990.00, 2, 250, 100)
               ON CONFLICT (code) DO NOTHING"""
        )
        db.execute(
            """INSERT INTO plans (code, name, monthly_omr, annual_omr, monthly_php, annual_php, max_employees, whatsapp_quota, sms_quota)
               VALUES ('standard', 'Standard Plan', 8.000, 80.000, 1199.00, 11990.00, 5, 1000, 400)
               ON CONFLICT (code) DO NOTHING"""
        )
        # Sync latest bundled app_release.json metadata into app_releases table
        rel_meta = {"version_code": 2, "version_name": "1.0.2", "release_notes": "Latest LaundryExpress POS update.", "force_update": False}
        if APP_RELEASE_JSON_PATH.exists():
            try:
                rel_meta.update(json.loads(APP_RELEASE_JSON_PATH.read_text(encoding="utf-8")))
            except Exception:
                pass
        existing_rel = db.fetchone("SELECT * FROM app_releases WHERE id = 1")
        disk_vcode = int(rel_meta["version_code"])
        disk_vname = str(rel_meta["version_name"])
        disk_notes = str(rel_meta["release_notes"])
        should_sync_rel = (
            not existing_rel
            or disk_vcode > int(existing_rel["version_code"])
            or (
                disk_vcode == int(existing_rel["version_code"])
                and (str(existing_rel.get("version_name") or "") != disk_vname or str(existing_rel.get("release_notes") or "") != disk_notes)
            )
        )
        if should_sync_rel:
            db.execute(
                """INSERT INTO app_releases (id, version_code, version_name, release_notes, force_update, updated_at)
                   VALUES (1, ?, ?, ?, ?, ?)
                   ON CONFLICT (id) DO UPDATE SET
                     version_code = EXCLUDED.version_code,
                     version_name = EXCLUDED.version_name,
                     release_notes = EXCLUDED.release_notes,
                     force_update = EXCLUDED.force_update,
                     updated_at = EXCLUDED.updated_at""",
                (
                    disk_vcode,
                    disk_vname,
                    disk_notes,
                    1 if rel_meta.get("force_update") else 0,
                    utc_now_iso(),
                ),
            )

        # Normalize any non-PHP currency records to PHP (PhP-only SaaS configuration)
        db.execute("UPDATE shops SET currency = 'PHP', decimals = 2 WHERE currency != 'PHP'")
        db.execute("UPDATE subscription_payments SET currency = 'PHP' WHERE currency != 'PHP'")
        db.execute("UPDATE shops SET name = 'LaundryExpress POS', app_label = 'LaundryExpress POS' WHERE name IN ('JB Laundry', 'JB Laundry Express') AND (app_label IS NULL OR app_label IN ('', 'JB Laundry', 'JB Laundry Express'))")

        # One-time catalog migration v2: seed the 6 editable Kg-range laundry load services on existing shops without overwriting future owner edits
        already_seeded_v2 = db.fetchone("SELECT id FROM audit_logs WHERE action = 'system.catalog_v2_seeded' LIMIT 1")
        if not already_seeded_v2:
            old_default_names = {
                "Regular Load (Kg)", "Shirt / Polo", "Pants / Trousers", "Jacket / Hoodie",
                "Dress / Barong", "Blanket / Comforter", "Bedsheet", "Suit (2-Pc)"
            }
            for sh_row in db.fetchall("SELECT id, catalog_json FROM shops"):
                existing_items: list[dict[str, Any]] = []
                if sh_row.get("catalog_json"):
                    try:
                        existing_items = sanitize_catalog_items(json.loads(sh_row["catalog_json"])) or []
                    except Exception:
                        existing_items = []
                has_load_svc = any(
                    it.get("unit") == "per_load" or "wash by staff" in str(it.get("en") or "").lower() or "self service" in str(it.get("en") or "").lower()
                    for it in existing_items
                )
                if not has_load_svc:
                    # Keep any custom items the owner created (or Blanket/Comforter/Bedsheet add-ons), prepend the 6 new Kg-range load services
                    kept_custom = [
                        it for it in existing_items
                        if it.get("en") not in old_default_names or it.get("en") in ("Blanket / Comforter", "Bedsheet")
                    ]
                    merged_cat = [dict(x) for x in DEFAULT_SHOP_CATALOG]
                    used_ids = {int(x["id"]) for x in merged_cat}
                    for cit in kept_custom:
                        if any(x["en"].lower() == str(cit.get("en") or "").lower() for x in merged_cat):
                            continue
                        cid = int(cit.get("id") or 200)
                        while cid in used_ids:
                            cid += 1
                        used_ids.add(cid)
                        cp = dict(cit)
                        cp["id"] = cid
                        merged_cat.append(cp)
                    db.execute("UPDATE shops SET catalog_json = ? WHERE id = ?", (json.dumps(merged_cat), sh_row["id"]))
            db.execute(
                "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (NULL, 'system', 'system.catalog_v2_seeded', 'Seeded editable Kg-range laundry load services', ?)",
                (utc_now_iso(),),
            )

        # Seed default demo shop if database is fresh
        existing_demo = db.fetchone("SELECT id FROM shops WHERE phone = ?", ("+639171234567",))
        if not existing_demo:
            now = utc_now_iso()
            exp = (utc_now() + timedelta(days=30)).strftime("%Y-%m-%d")
            grace = (utc_now() + timedelta(days=37)).strftime("%Y-%m-%d")
            shop_row = db.fetchone(
                """INSERT INTO shops (phone, owner_mobile, name, app_label, owner_name, prefix, next_seq, currency, decimals, vat_rate,
                   is_active, plan_code, billing_cycle, subscription_status, expires_at, grace_ends_at, whatsapp_enabled, created_at)
                   VALUES ('+639171234567', '+639171234567', 'LaundryExpress POS', 'LaundryExpress POS', 'Shop Owner', 'JB', 1001, 'PHP', 2, 12.0,
                           1, 'standard', 'monthly', 'active', ?, ?, 1, ?)
                   RETURNING id""",
                (exp, grace, now),
            )
            s_id = int(shop_row["id"])
            db.execute(
                """INSERT INTO subscription_payments (shop_id, plan_code, billing_cycle, currency, amount, reference, paid_at)
                   VALUES (?, 'standard', 'monthly', 'PHP', 1199.00, 'SEED-SUB-001', ?)""",
                (s_id, now),
            )
            db.execute(
                """INSERT INTO support_tickets (shop_id, subject, category, status, owner_consent_granted, created_at)
                   VALUES (?, 'Verify 58mm Bluetooth thermal printer alignment', 'printer', 'open', 0, ?)""",
                (s_id, now),
            )
        else:
            s_id = int(existing_demo["id"])

        now_seed = utc_now_iso()
        for demo_mob in ("09170000001", "+639171234567"):
            db.execute(
                """INSERT INTO shop_users (shop_id, name, mobile, password_hash, role, is_active, created_at)
                   VALUES (?, 'Shop Owner', ?, ?, 'owner', 1, ?)
                   ON CONFLICT (shop_id, mobile) DO NOTHING""",
                (s_id, demo_mob, hash_password("1234"), now_seed),
            )


def resolve_shop_subscription_status(db: DbSession, shop: dict[str, Any]) -> dict[str, Any]:
    """Automatically evaluates trial/subscription expiry and 7-day grace period."""
    if shop["subscription_status"] == "expired_readonly":
        return shop
    today = utc_now().strftime("%Y-%m-%d")
    exp = shop.get("expires_at") or today
    grace = shop.get("grace_ends_at") or exp

    new_status = shop["subscription_status"]
    if today > grace:
        new_status = "expired_readonly"
    elif today > exp:
        new_status = "grace_period"

    if new_status != shop["subscription_status"]:
        db.execute("UPDATE shops SET subscription_status = ? WHERE id = ?", (new_status, shop["id"]))
        shop = dict(shop)
        shop["subscription_status"] = new_status
    return shop


def clean_display_phone(phone_val: str) -> str:
    return (phone_val or "").split("#", 1)[0].strip()


def mobile_variants(phone_val: str) -> list[str]:
    raw = clean_display_phone(phone_val)
    if not raw:
        return []
    digits = "".join(ch for ch in raw if ch.isdigit())
    variants: list[str] = []
    for cand in (raw, digits):
        if cand and cand not in variants:
            variants.append(cand)
    core10 = ""
    if len(digits) == 11 and digits.startswith("09"):
        core10 = digits[1:]
    elif len(digits) == 12 and digits.startswith("639"):
        core10 = digits[2:]
    elif len(digits) == 10 and digits.startswith("9"):
        core10 = digits
    if core10:
        for cand in ("0" + core10, "+63" + core10, "63" + core10, core10):
            if cand not in variants:
                variants.append(cand)
    return variants


DEFAULT_STAFF_PERMISSIONS: dict[str, bool] = {
    "dashboard": True,
    "billing": True,
    "orders": True,
    "payments": True,
    "customers": True,
    "reports": False,
    "settings": False,
    "store_switch": False,
    "void_edit": False,
}
OWNER_PERMISSIONS: dict[str, bool] = {k: True for k in DEFAULT_STAFF_PERMISSIONS}


def parse_edit_log(raw: Any) -> list[dict[str, Any]]:
    if not raw:
        return []
    try:
        val = json.loads(raw) if isinstance(raw, str) else raw
        return [x for x in val if isinstance(x, dict)][-30:] if isinstance(val, list) else []
    except Exception:
        return []


def serialize_order_row(r: dict[str, Any]) -> dict[str, Any]:
    try:
        items = json.loads(r.get("items_json") or "[]")
    except Exception:
        items = []
    return {
        "id": r["id"],
        "orderNumber": r["order_number"],
        "invoiceNumber": r["invoice_number"],
        "customerId": r.get("customer_id"),
        "customerName": r["customer_name"],
        "customerMobile": r.get("customer_mobile") or "",
        "items": items,
        "garments": r["garments"],
        "subtotal": r["subtotal"],
        "discountAmount": r["discount_amount"],
        "vatAmount": r["vat_amount"],
        "totalAmount": r["total_amount"],
        "amountPaid": r["amount_paid"],
        "balanceDue": r["balance_due"],
        "paymentStatus": r["payment_status"],
        "stage": r["stage"],
        "notes": r.get("notes") or "",
        "orderedAt": r["ordered_at"],
        "expectedDate": r["expected_date"],
        "voided": bool(r.get("voided") or 0),
        "voidReason": r.get("void_reason") or "",
        "voidedAt": r.get("voided_at") or "",
        "voidedBy": r.get("voided_by") or "",
        "createdBy": r.get("created_by") or "",
        "createdByRole": r.get("created_by_role") or "",
        "paymentMethod": r.get("payment_method") or "",
        "editLog": parse_edit_log(r.get("edit_log_json")),
        "synced": True,
    }


def serialize_payment_row(p: dict[str, Any]) -> dict[str, Any]:
    return {
        "id": p["id"],
        "orderId": p["order_id"],
        "type": p["type"],
        "method": p["method"],
        "amount": p["amount"],
        "paidAt": p["paid_at"],
        "collectedBy": p.get("collected_by") or "",
        "collectedByRole": p.get("collected_by_role") or "",
    }


def parse_user_permissions(user_row: dict[str, Any] | None) -> dict[str, bool]:
    if not user_row or str(user_row.get("role") or "").lower() == "owner":
        return dict(OWNER_PERMISSIONS)
    raw = user_row.get("permissions_json")
    parsed: dict[str, Any] = {}
    if raw:
        try:
            parsed = json.loads(raw) if isinstance(raw, str) else dict(raw)
        except Exception:
            parsed = {}
    perms = {k: bool(parsed.get(k, dv)) for k, dv in DEFAULT_STAFF_PERMISSIONS.items()}
    view_keys = ("dashboard", "billing", "orders", "customers", "reports", "settings")
    if not any(perms[vk] for vk in view_keys):
        perms["orders"] = True
    return perms


def prune_expired_sessions(db: DbSession) -> None:
    cutoff = (utc_now() - timedelta(hours=12)).strftime("%Y-%m-%dT%H:%M:%SZ")
    db.execute("DELETE FROM active_sessions WHERE last_seen_at < ?", (cutoff,))


def get_shop_plan_limits(db: DbSession, shop: dict[str, Any]) -> dict[str, Any]:
    plan = db.fetchone("SELECT code, name, max_employees FROM plans WHERE code = ?", (shop["plan_code"],)) or {
        "code": shop["plan_code"],
        "name": shop["plan_code"].capitalize(),
        "max_employees": 2,
    }
    max_staff = max(1, int(plan.get("max_employees") or 2))
    return {
        "plan_code": plan["code"],
        "plan_name": plan["name"],
        "max_staff": max_staff,
        "max_total_logins": 1 + max_staff,
    }


def get_eligible_staff_ids_for_shop(db: DbSession, shop_id: int, max_staff: int) -> set[int]:
    rows = db.fetchall(
        "SELECT id FROM shop_users WHERE shop_id = ? AND role != 'owner' AND is_active = 1 ORDER BY id ASC",
        (shop_id,),
    )
    return {int(r["id"]) for r in rows[:max_staff]}


def get_shop_staff_and_sessions(db: DbSession, shop_id: int, max_staff: int) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    prune_expired_sessions(db)
    eligible = get_eligible_staff_ids_for_shop(db, shop_id, max_staff)
    staff_rows = db.fetchall(
        "SELECT id, shop_id, name, mobile, role, is_active, permissions_json, created_at FROM shop_users WHERE shop_id = ? AND role != 'owner' ORDER BY id ASC",
        (shop_id,),
    )
    staff_out = []
    for sr in staff_rows:
        uid = int(sr["id"])
        staff_out.append({
            "id": uid,
            "shop_id": int(sr["shop_id"]),
            "name": sr["name"],
            "mobile": sr["mobile"],
            "role": sr["role"],
            "is_active": bool(sr["is_active"]),
            "within_plan_limit": (uid in eligible) if sr["is_active"] else False,
            "permissions": parse_user_permissions(sr),
            "created_at": sr["created_at"],
        })
    sess_rows = db.fetchall(
        "SELECT session_id, shop_id, user_id, role, device_id, user_name, mobile, last_seen_at, created_at FROM active_sessions WHERE shop_id = ? ORDER BY last_seen_at DESC",
        (shop_id,),
    )
    return (staff_out, [dict(x) for x in sess_rows])


DEFAULT_SHOP_CATALOG: list[dict[str, Any]] = [
    {
        "id": 101,
        "en": "Wash by Staff (Wash, Dry, and Fold)",
        "svcEn": "With No Detergent and No FabCon",
        "unit": "per_load",
        "minKg": 9.0,
        "maxKg": 9.0,
        "isMinLoad": True,
        "kgRange": "9kg (Maximum Load)",
        "rate": 170.00,
    },
    {
        "id": 102,
        "en": "Wash by Staff (Wash, Dry, and Fold)",
        "svcEn": "With No Detergent and No FabCon",
        "unit": "per_load",
        "minKg": 10.0,
        "maxKg": 13.0,
        "isMinLoad": False,
        "kgRange": "10-13kg",
        "rate": 225.00,
    },
    {
        "id": 103,
        "en": "Self Service",
        "svcEn": "Customer will Wash, Dry, and Fold",
        "unit": "per_load",
        "minKg": 9.0,
        "maxKg": 9.0,
        "isMinLoad": True,
        "kgRange": "9kg (Maximum Load)",
        "rate": 135.00,
    },
    {
        "id": 104,
        "en": "Self Service",
        "svcEn": "Customer will Wash, Dry, and Fold",
        "unit": "per_load",
        "minKg": 10.0,
        "maxKg": 13.0,
        "isMinLoad": False,
        "kgRange": "10-13kg",
        "rate": 180.00,
    },
    {
        "id": 105,
        "en": "Service including Soap and FabCon",
        "svcEn": "Wash, Dry, Fold (with Soap & FabCon)",
        "unit": "per_load",
        "minKg": 9.0,
        "maxKg": 9.0,
        "isMinLoad": True,
        "kgRange": "9kg (Maximum Load)",
        "rate": 240.00,
    },
    {
        "id": 106,
        "en": "Service including Soap and FabCon",
        "svcEn": "Wash, Dry, Fold (with Soap & FabCon)",
        "unit": "per_load",
        "minKg": 10.0,
        "maxKg": 13.0,
        "isMinLoad": False,
        "kgRange": "10-13kg",
        "rate": 295.00,
    },
    {
        "id": 107,
        "en": "Blanket / Comforter",
        "svcEn": "Washing & Drying",
        "unit": "per_piece",
        "rate": 180.00,
    },
    {
        "id": 108,
        "en": "Bedsheet",
        "svcEn": "Washing & Drying",
        "unit": "per_piece",
        "rate": 100.00,
    },
]


def format_kg_num(v: float) -> str:
    return str(int(v)) if abs(v - round(v)) < 1e-6 else f"{v:.1f}".rstrip("0").rstrip(".")


def build_kg_range_label(min_kg: float, max_kg: float, is_min_load: bool) -> str:
    if is_min_load:
        top = max_kg if max_kg > 0 else min_kg
        return f"{format_kg_num(top)}kg (Maximum Load)" if top > 0 else "Maximum Load"
    if min_kg > 0 and max_kg > 0:
        if abs(min_kg - max_kg) < 1e-6:
            return f"{format_kg_num(max_kg)}kg"
        return f"{format_kg_num(min_kg)}-{format_kg_num(max_kg)}kg"
    if max_kg > 0:
        return f"Up to {format_kg_num(max_kg)}kg"
    if min_kg > 0:
        return f"{format_kg_num(min_kg)}kg+"
    return ""


def sanitize_catalog_items(raw_cat: Any) -> list[dict[str, Any]] | None:
    if not isinstance(raw_cat, list):
        return None
    cleaned: list[dict[str, Any]] = []
    for idx, it in enumerate(raw_cat):
        if not isinstance(it, dict):
            continue
        name = str(it.get("en") or it.get("name") or "").strip()
        if not name:
            continue
        svc = str(it.get("svcEn") or it.get("svc") or "Wash, Dry, and Fold").strip() or "Wash, Dry, and Fold"
        raw_unit = str(it.get("unit") or "").strip()
        unit = raw_unit if raw_unit in ("per_load", "per_kg", "per_piece") else "per_piece"
        try:
            rate = round(max(0.0, float(it.get("rate") or 0)), 2)
        except Exception:
            rate = 0.0
        try:
            item_id = int(it.get("id") or (idx + 1))
        except Exception:
            item_id = idx + 1
        entry: dict[str, Any] = {
            "id": item_id,
            "en": name[:80],
            "svcEn": svc[:80],
            "unit": unit,
            "rate": rate,
        }
        if unit == "per_load":
            try:
                min_kg = round(max(0.0, float(it.get("minKg") or 0)), 2)
            except Exception:
                min_kg = 0.0
            try:
                max_kg = round(max(0.0, float(it.get("maxKg") or min_kg)), 2)
            except Exception:
                max_kg = min_kg
            if max_kg < min_kg and max_kg > 0:
                min_kg, max_kg = max_kg, min_kg
            is_min_load = bool(it.get("isMinLoad"))
            custom_lbl = str(it.get("kgRange") or "").strip().replace("Minimum Load", "Maximum Load").replace("minimum load", "Maximum Load")[:40]
            computed_lbl = build_kg_range_label(min_kg, max_kg, is_min_load)
            entry["minKg"] = min_kg
            entry["maxKg"] = max_kg
            entry["isMinLoad"] = is_min_load
            entry["kgRange"] = computed_lbl or custom_lbl or "Per Load"
        cleaned.append(entry)
    return cleaned


def serialize_shop_payload(shop: dict[str, Any], max_staff: int | None = None) -> dict[str, Any]:
    label = shop.get("app_label") or shop["name"]
    disp_phone = clean_display_phone(shop["phone"])
    contact_ph = (shop.get("contact_phone") or "").strip() or disp_phone
    addr = (shop.get("address") or "").strip()
    vat_reg = (shop.get("vat_reg") or "").strip()
    parsed_cat = None
    if shop.get("catalog_json"):
        try:
            parsed_cat = sanitize_catalog_items(json.loads(shop["catalog_json"]))
        except Exception:
            parsed_cat = None
    if parsed_cat is None:
        parsed_cat = [dict(x) for x in DEFAULT_SHOP_CATALOG]
    out: dict[str, Any] = {
        "id": int(shop["id"]),
        "name": label,
        "appLabel": label,
        "phone": contact_ph,
        "contactPhone": contact_ph,
        "address": addr,
        "vatReg": vat_reg,
        "ownerMobile": shop.get("owner_mobile") or disp_phone,
        "prefix": shop["prefix"],
        "nextSeq": shop["next_seq"],
        "currency": "PHP",
        "decimals": 2,
        "vatEnabled": bool(shop.get("vat_enabled") or 0),
        "vatRate": shop["vat_rate"],
        "subscriptionPlan": "14-Day Trial" if shop["plan_code"] == "trial" else shop["plan_code"].capitalize(),
        "subscriptionStatus": shop["subscription_status"],
        "expiresAt": shop["expires_at"],
        "graceEndsAt": shop["grace_ends_at"],
    }
    if parsed_cat is not None:
        out["catalog"] = parsed_cat
    if max_staff is not None:
        out["maxStaff"] = max_staff
    return out


def create_new_branch_shop(
    db: DbSession,
    owner_mobile: str,
    shop_name: str,
    owner_name: str = "Shop Owner",
    prefix: str = "JB",
    plan_code: str = "starter",
    parent_shop_id: int | None = None,
) -> dict[str, Any]:
    base_mobile = clean_display_phone(owner_mobile or "+639171234567")
    candidate_phone = base_mobile
    branch_idx = 2
    while db.fetchone("SELECT id FROM shops WHERE phone = ?", (candidate_phone,)):
        candidate_phone = f"{base_mobile}#B{branch_idx}"
        branch_idx += 1

    resolved_parent_id: int | None = None
    if parent_shop_id:
        p_row = db.fetchone("SELECT id, parent_shop_id FROM shops WHERE id = ?", (parent_shop_id,))
        if p_row:
            resolved_parent_id = int(p_row["parent_shop_id"] or p_row["id"])
    if resolved_parent_id is None:
        existing_main = db.fetchone(
            "SELECT id, parent_shop_id FROM shops WHERE (owner_mobile = ? OR phone = ?) ORDER BY id ASC",
            (base_mobile, base_mobile),
        )
        if existing_main:
            resolved_parent_id = int(existing_main["parent_shop_id"] or existing_main["id"])

    now = utc_now_iso()
    clean_plan = (plan_code or "trial").strip().lower()
    is_trial_plan = clean_plan == "trial"
    duration_days = FREE_TRIAL_DAYS if is_trial_plan else 30
    cycle = "trial" if is_trial_plan else "monthly"
    sub_status = "trialing" if is_trial_plan else "active"
    exp = (utc_now() + timedelta(days=duration_days)).strftime("%Y-%m-%d")
    grace = (utc_now() + timedelta(days=duration_days + GRACE_PERIOD_DAYS)).strftime("%Y-%m-%d")
    clean_pfx = (prefix or "JB").strip().upper()[:10] or "JB"
    inserted = db.fetchone(
        """INSERT INTO shops (phone, owner_mobile, parent_shop_id, name, app_label, owner_name, prefix, next_seq, currency, decimals, vat_rate,
           is_active, plan_code, billing_cycle, subscription_status, expires_at, grace_ends_at, whatsapp_enabled, created_at)
           VALUES (?, ?, ?, ?, ?, ?, ?, 1001, 'PHP', 2, 12.0, 1, ?, ?, ?, ?, ?, 1, ?)
           RETURNING id""",
        (candidate_phone, base_mobile, resolved_parent_id, shop_name, shop_name, owner_name, clean_pfx, clean_plan, cycle, sub_status, exp, grace, now),
    )
    return db.fetchone("SELECT * FROM shops WHERE id = ?", (inserted["id"],))  # type: ignore[return-value]


def get_accessible_shops(
    db: DbSession,
    mobile: str,
    role: str,
    primary_shop_id: int,
    user_id: int = 0,
) -> list[dict[str, Any]]:
    clean_mob = clean_display_phone(mobile)
    resolved_role = (role or "owner").strip().lower()

    if user_id and not clean_mob:
        u_row = db.fetchone("SELECT mobile, role, shop_id FROM shop_users WHERE id = ?", (user_id,))
        if u_row:
            clean_mob = clean_display_phone(u_row["mobile"])
            if not role:
                resolved_role = str(u_row["role"] or "owner").lower()
            if not primary_shop_id:
                primary_shop_id = int(u_row["shop_id"] or 0)

    prim_row = db.fetchone("SELECT * FROM shops WHERE id = ? AND is_active = 1", (primary_shop_id,)) if primary_shop_id else None
    seen_ids: set[int] = set()
    result: list[dict[str, Any]] = []

    def add_shop_row(r: dict[str, Any] | None) -> None:
        if not r or not r.get("is_active"):
            return
        sid = int(r["id"])
        if sid not in seen_ids:
            seen_ids.add(sid)
            result.append(resolve_shop_subscription_status(db, r))

    if resolved_role == "owner":
        # 1. Include the entire Main Store -> Branch family tree of primary_shop_id
        if prim_row:
            root_id = int(prim_row.get("parent_shop_id") or prim_row["id"])
            family_rows = db.fetchall(
                "SELECT * FROM shops WHERE is_active = 1 AND (id = ? OR parent_shop_id = ?) ORDER BY id ASC",
                (root_id, root_id),
            )
            for fr in family_rows:
                add_shop_row(fr)

        # 2. Collect all mobile variants from user mobile + primary shop owner_mobile
        all_variants: list[str] = []
        for mv in mobile_variants(clean_mob):
            if mv not in all_variants:
                all_variants.append(mv)
        if prim_row:
            for mv in mobile_variants(prim_row.get("owner_mobile") or prim_row["phone"]):
                if mv not in all_variants:
                    all_variants.append(mv)

        if all_variants:
            ph = ",".join("?" for _ in all_variants)
            rows = db.fetchall(
                f"""SELECT * FROM shops s
                    WHERE s.is_active = 1
                      AND (
                        s.owner_mobile IN ({ph})
                        OR s.phone IN ({ph})
                        OR EXISTS (
                          SELECT 1 FROM shop_users su
                          WHERE su.shop_id = s.id AND su.is_active = 1 AND su.mobile IN ({ph})
                        )
                      )
                    ORDER BY s.id ASC""",
                tuple(all_variants) * 3,
            )
            for r in rows:
                add_shop_row(r)
                # Also include any child branches attached to any matched Main Store
                rid = int(r.get("parent_shop_id") or r["id"])
                kids = db.fetchall(
                    "SELECT * FROM shops WHERE is_active = 1 AND (id = ? OR parent_shop_id = ?) ORDER BY id ASC",
                    (rid, rid),
                )
                for k in kids:
                    add_shop_row(k)
    else:
        all_variants = mobile_variants(clean_mob)
        if all_variants:
            ph = ",".join("?" for _ in all_variants)
            rows = db.fetchall(
                f"""SELECT * FROM shops s
                    WHERE s.is_active = 1
                      AND EXISTS (
                        SELECT 1 FROM shop_users su
                        WHERE su.shop_id = s.id AND su.is_active = 1 AND su.mobile IN ({ph})
                      )
                    ORDER BY s.id ASC""",
                tuple(all_variants),
            )
            for r in rows:
                add_shop_row(r)

    if prim_row:
        add_shop_row(prim_row)

    # Sort Main Stores before Branches deterministically in Python (100% PostgreSQL & SQLite compatible)
    result.sort(key=lambda x: (1 if x.get("parent_shop_id") else 0, int(x["id"])))
    return result


def build_linked_stores_performance(
    db: DbSession,
    shops_list: list[dict[str, Any]],
) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    # Bucket "today" / "this month" by Philippine local time (UTC+8), not UTC.
    # ordered_at is stored as a UTC ISO string, so convert local day/month boundaries to UTC ranges.
    ph_offset = timedelta(hours=8)
    ph_now = utc_now() + ph_offset
    ph_day_start = ph_now.replace(hour=0, minute=0, second=0, microsecond=0)
    ph_month_start = ph_day_start.replace(day=1)
    ph_next_month = (ph_month_start + timedelta(days=32)).replace(day=1)
    iso_fmt = "%Y-%m-%dT%H:%M:%S"
    day_from = (ph_day_start - ph_offset).strftime(iso_fmt)
    day_to = (ph_day_start + timedelta(days=1) - ph_offset).strftime(iso_fmt)
    month_from = (ph_month_start - ph_offset).strftime(iso_fmt)
    month_to = (ph_next_month - ph_offset).strftime(iso_fmt)
    stores_perf: list[dict[str, Any]] = []
    totals = {
        "store_count": len(shops_list),
        "today_orders": 0,
        "today_sales": 0.0,
        "month_sales": 0.0,
        "total_orders": 0,
        "total_sales": 0.0,
        "collected_amount": 0.0,
        "outstanding_balance": 0.0,
        "pending_count": 0,
        "processing_count": 0,
        "ready_count": 0,
        "delivered_count": 0,
    }

    for s in shops_list:
        sid = int(s["id"])
        agg = db.fetchone(
            """SELECT
                 COUNT(*) AS total_orders,
                 COALESCE(SUM(total_amount), 0) AS total_sales,
                 COALESCE(SUM(amount_paid), 0) AS collected_amount,
                 COALESCE(SUM(balance_due), 0) AS outstanding_balance,
                 COALESCE(SUM(CASE WHEN ordered_at >= ? AND ordered_at < ? THEN 1 ELSE 0 END), 0) AS today_orders,
                 COALESCE(SUM(CASE WHEN ordered_at >= ? AND ordered_at < ? THEN total_amount ELSE 0 END), 0) AS today_sales,
                 COALESCE(SUM(CASE WHEN ordered_at >= ? AND ordered_at < ? THEN total_amount ELSE 0 END), 0) AS month_sales,
                 COALESCE(SUM(CASE WHEN stage = 'received' THEN 1 ELSE 0 END), 0) AS pending_count,
                 COALESCE(SUM(CASE WHEN stage IN ('processing', 'washing', 'ironing') THEN 1 ELSE 0 END), 0) AS processing_count,
                 COALESCE(SUM(CASE WHEN stage = 'ready' THEN 1 ELSE 0 END), 0) AS ready_count,
                 COALESCE(SUM(CASE WHEN stage = 'delivered' THEN 1 ELSE 0 END), 0) AS delivered_count
               FROM orders
               WHERE shop_id = ? AND COALESCE(voided, 0) = 0""",
            (day_from, day_to, day_from, day_to, month_from, month_to, sid),
        ) or {}

        item = {
            "id": sid,
            "name": s.get("app_label") or s["name"],
            "appLabel": s.get("app_label") or s["name"],
            "isBranch": bool(s.get("parent_shop_id")),
            "parentShopId": s.get("parent_shop_id"),
            "prefix": s["prefix"],
            "phone": (s.get("contact_phone") or "").strip() or clean_display_phone(s["phone"]),
            "contactPhone": (s.get("contact_phone") or "").strip() or clean_display_phone(s["phone"]),
            "address": (s.get("address") or "").strip(),
            "ownerMobile": s.get("owner_mobile") or clean_display_phone(s["phone"]),
            "subscriptionPlan": s["plan_code"].capitalize(),
            "subscriptionStatus": s["subscription_status"],
            "expiresAt": s["expires_at"],
            "today_orders": int(agg.get("today_orders") or 0),
            "today_sales": round(float(agg.get("today_sales") or 0), 2),
            "month_sales": round(float(agg.get("month_sales") or 0), 2),
            "total_orders": int(agg.get("total_orders") or 0),
            "total_sales": round(float(agg.get("total_sales") or 0), 2),
            "collected_amount": round(float(agg.get("collected_amount") or 0), 2),
            "outstanding_balance": round(float(agg.get("outstanding_balance") or 0), 2),
            "pending_count": int(agg.get("pending_count") or 0),
            "processing_count": int(agg.get("processing_count") or 0),
            "ready_count": int(agg.get("ready_count") or 0),
            "delivered_count": int(agg.get("delivered_count") or 0),
        }
        stores_perf.append(item)

        totals["today_orders"] += item["today_orders"]
        totals["today_sales"] = round(totals["today_sales"] + item["today_sales"], 2)
        totals["month_sales"] = round(totals["month_sales"] + item["month_sales"], 2)
        totals["total_orders"] += item["total_orders"]
        totals["total_sales"] = round(totals["total_sales"] + item["total_sales"], 2)
        totals["collected_amount"] = round(totals["collected_amount"] + item["collected_amount"], 2)
        totals["outstanding_balance"] = round(totals["outstanding_balance"] + item["outstanding_balance"], 2)
        totals["pending_count"] += item["pending_count"]
        totals["processing_count"] += item["processing_count"]
        totals["ready_count"] += item["ready_count"]
        totals["delivered_count"] += item["delivered_count"]

    return (stores_perf, totals)


def ensure_or_create_shop(
    db: DbSession,
    shop_phone: str,
    shop_name: str = "LaundryExpress POS",
    owner_name: str = "Shop Owner",
    currency: str = "PHP",
    plan_code: str = "starter",
) -> dict[str, Any]:
    clean_phone = (shop_phone or "+639171234567").strip()
    row = db.fetchone("SELECT * FROM shops WHERE phone = ?", (clean_phone,))
    if row:
        return resolve_shop_subscription_status(db, row)

    now = utc_now_iso()
    exp = (utc_now() + timedelta(days=FREE_TRIAL_DAYS)).strftime("%Y-%m-%d")
    grace = (utc_now() + timedelta(days=FREE_TRIAL_DAYS + GRACE_PERIOD_DAYS)).strftime("%Y-%m-%d")
    disp_owner_mob = clean_display_phone(clean_phone)
    inserted = db.fetchone(
        """INSERT INTO shops (phone, owner_mobile, name, app_label, owner_name, prefix, next_seq, currency, decimals, vat_rate,
           is_active, plan_code, billing_cycle, subscription_status, expires_at, grace_ends_at, whatsapp_enabled, created_at)
           VALUES (?, ?, ?, ?, ?, 'JB', 1001, 'PHP', 2, 12.0, 1, ?, 'trial', 'trialing', ?, ?, 1, ?)
           RETURNING id""",
        (clean_phone, disp_owner_mob, shop_name, shop_name, owner_name, plan_code, exp, grace, now),
    )
    return db.fetchone("SELECT * FROM shops WHERE id = ?", (inserted["id"],))  # type: ignore[return-value]


def mask_public_mobile(mob: str) -> str:
    s = (mob or "").strip()
    if len(s) <= 5:
        return "***" if s else ""
    return s[:4] + ("*" * max(3, len(s) - 7)) + s[-3:]


def render_public_order_tracker_html(
    shop: dict[str, Any] | None,
    order: dict[str, Any] | None,
    req_shop_id: int,
    req_order_no: str,
) -> str:
    esc = html_lib.escape
    shop_title = esc((shop.get("app_label") or shop.get("name") or "LaundryExpress POS") if shop else "LaundryExpress POS")
    shop_phone = ((shop.get("contact_phone") or "").strip() or clean_display_phone(shop["phone"])) if shop and shop.get("phone") else ""
    shop_addr = ((shop.get("address") or "").strip()) if shop else ""
    clean_tel = "".join(ch for ch in shop_phone if ch.isdigit() or ch == "+")

    stages_meta = [
        ("received", "Received", "📥"),
        ("processing", "Processing", "🧺"),
        ("washing", "Washing", "🫧"),
        ("ironing", "Ironing & Folding", "♨️"),
        ("ready", "Ready for Collection", "✅"),
        ("delivered", "Delivered / Claimed", "🎉"),
    ]

    if not order:
        return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta http-equiv="refresh" content="20">
<title>Track Order {esc(req_order_no)} — {shop_title}</title>
<style>
  body {{ margin:0; font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif; background:#F8FAFC; color:#0F172A; padding:18px; }}
  .box {{ max-width:480px; margin:16px auto; background:#fff; border:1px solid #E2E8F0; border-radius:18px; padding:22px; box-shadow:0 6px 20px rgba(15,23,42,0.06); }}
  .pill {{ display:inline-block; background:#E0F2FE; color:#0369A1; font-size:11px; font-weight:800; padding:4px 10px; border-radius:999px; }}
  .btn {{ display:inline-block; text-decoration:none; text-align:center; width:100%; box-sizing:border-box; margin-top:12px; padding:12px 16px; border-radius:12px; font-weight:800; background:#0284C7; color:#fff; }}
</style>
</head>
<body>
  <div class="box">
    <span class="pill">FREE LIVE ORDER TRACKER</span>
    <h1 style="margin:10px 0 4px;font-size:22px">{shop_title}</h1>
    <div style="font-size:14px;color:#64748B;margin-bottom:14px">Order No: <b>{esc(req_order_no or 'N/A')}</b></div>
    <div style="background:#FEF3C7;border:1px solid #FDE68A;color:#92400E;padding:13px;border-radius:12px;font-size:13px;line-height:1.45">
      <b>⏳ Waiting for Store Cloud Sync...</b><br>
      Your order receipt was created at the store. Live stage updates will appear here automatically as soon as the store device syncs online (this page auto-refreshes every 20 seconds).
    </div>
    <a class="btn" href="">🔄 Refresh Order Status</a>
  </div>
</body>
</html>"""

    cur_stage = str(order.get("stage") or "received").lower()
    if order.get("voided"):
        return f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<title>Order Cancelled</title></head>
<body style="margin:0;font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif;background:#F1F5F9;color:#0F172A;padding:18px">
  <div style="max-width:460px;margin:0 auto;background:#fff;border-radius:18px;padding:20px;box-shadow:0 8px 24px rgba(15,23,42,0.08)">
    <h1 style="margin:0 0 4px;font-size:22px">{shop_title}</h1>
    <div style="font-size:14px;color:#64748B;margin-bottom:14px">Order No: <b>{esc(order.get('order_number') or req_order_no or 'N/A')}</b></div>
    <div style="background:#FFF1F2;border:1px solid #FECDD3;color:#9F1239;padding:13px;border-radius:12px;font-size:14px;font-weight:700">
      This order was cancelled by the store. Please contact the shop if you have questions.
    </div>
  </div>
</body></html>"""
    cur_rank = STAGE_RANK.get(cur_stage, 1)
    try:
        items = json.loads(order.get("items_json") or "[]")
    except Exception:
        items = []

    is_ready = cur_stage == "ready"
    is_delivered = cur_stage == "delivered"
    banner_bg = "#DCFCE7" if (is_ready or is_delivered) else "#E0F2FE"
    banner_fg = "#166534" if (is_ready or is_delivered) else "#0369A1"
    cur_label = next((lbl for code, lbl, _ in stages_meta if code == cur_stage), cur_stage.capitalize())
    banner_msg = (
        "🎉 Good news! Your laundry is READY FOR COLLECTION at the shop."
        if is_ready
        else ("✅ This laundry order has been claimed / delivered. Thank you!" if is_delivered else f"Current Laundry Status: {cur_label}")
    )

    steps_html = ""
    for code, lbl, ico in stages_meta:
        r = STAGE_RANK.get(code, 1)
        done = r < cur_rank or is_delivered
        active = (code == cur_stage) and not is_delivered
        dot_bg = "#16A34A" if (done or (active and is_ready)) else ("#0284C7" if active else "#E2E8F0")
        txt_col = "#0F172A" if (done or active) else "#94A3B8"
        badge = "✓ Done" if done else ("● Current Stage" if active else "Pending")
        steps_html += (
            f'<div style="display:flex;align-items:center;justify-content:space-between;padding:9px 11px;border-radius:11px;margin-bottom:6px;'
            f'background:{"#F0F9FF;border:1.5px solid #0284C7" if active else ("#F0FDF4" if done else "#F8FAFC")}">'
            f'<div style="display:flex;align-items:center;gap:10px">'
            f'<span style="width:26px;height:26px;border-radius:999px;display:inline-flex;align-items:center;justify-content:center;background:{dot_bg};color:#fff;font-size:13px;font-weight:800">{ico}</span>'
            f'<span style="font-weight:{"800" if active else "700"};font-size:14px;color:{txt_col}">{esc(lbl)}</span>'
            f'</div>'
            f'<span style="font-size:11px;font-weight:800;color:{"#0284C7" if active else ("#16A34A" if done else "#94A3B8")}">{badge}</span>'
            f'</div>'
        )

    items_html = ""
    for it in items:
        iname = esc(str(it.get("name") or "Laundry Item"))
        isvc = esc(str(it.get("svc") or ""))
        iqty = it.get("qty", 1)
        iunit = "kg" if it.get("unit") == "per_kg" else "pc"
        ilt = float(it.get("lineTotal", float(iqty or 0) * float(it.get("rate", 0))))
        items_html += (
            f'<div style="display:flex;justify-content:space-between;padding:6px 0;border-bottom:1px dashed #E2E8F0;font-size:13px">'
            f'<span><b>{iname}</b> ({iqty} {iunit}){" · " + isvc if isvc else ""}</span>'
            f'<b>&#8369; {ilt:.2f}</b>'
            f'</div>'
        )

    total_amt = float(order.get("total_amount") or 0)
    paid_amt = float(order.get("amount_paid") or 0)
    bal_amt = float(order.get("balance_due") or 0)
    p_stat = esc(str(order.get("payment_status") or "unpaid").upper())
    masked_mob = esc(mask_public_mobile(str(order.get("customer_mobile") or "")))
    cust_name = esc(str(order.get("customer_name") or "Walk-in Customer"))
    ord_date = esc(str(order.get("ordered_at") or "")[:16].replace("T", " "))
    exp_date = esc(str(order.get("expected_date") or "")[:10])
    upd_date = esc(str(order.get("updated_at") or "")[:16].replace("T", " "))

    contact_btns = ""
    if clean_tel:
        sms_q = urlencode({"body": f"Hi {(shop.get('app_label') or shop.get('name')) if shop else ''}, checking order {order.get('order_number') or ''}"})
        contact_btns = (
            f'<div style="display:grid;grid-template-columns:1fr 1fr;gap:8px;margin-top:12px">'
            f'<a href="tel:{esc(clean_tel)}" style="text-decoration:none;text-align:center;padding:11px;border-radius:11px;font-weight:800;font-size:13px;background:#F1F5F9;color:#0F172A">📞 Call Shop</a>'
            f'<a href="sms:{esc(clean_tel)}?{esc(sms_q)}" style="text-decoration:none;text-align:center;padding:11px;border-radius:11px;font-weight:800;font-size:13px;background:#F1F5F9;color:#0F172A">📩 SMS Shop</a>'
            f'</div>'
        )

    return f"""<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<meta http-equiv="refresh" content="20">
<title>{esc(str(order.get('order_number') or ''))} — {shop_title} Live Tracker</title>
<style>
  body {{ margin:0; font-family:system-ui,-apple-system,Segoe UI,Roboto,sans-serif; background:#F8FAFC; color:#0F172A; padding:14px; }}
  .wrap {{ max-width:480px; margin:8px auto 28px; }}
  .card {{ background:#fff; border:1px solid #E2E8F0; border-radius:18px; padding:18px; margin-bottom:12px; box-shadow:0 4px 16px rgba(15,23,42,0.05); }}
  .row-b {{ display:flex; align-items:center; justify-content:space-between; gap:8px; }}
</style>
</head>
<body>
  <div class="wrap">
    <div class="card">
      <div class="row-b">
        <span style="font-size:11px;font-weight:800;color:#0284C7;letter-spacing:0.6px">LAUNDRYEXPRESS LIVE ORDER TRACKER</span>
        <span style="font-size:11px;color:#64748B">Auto-updates 20s</span>
      </div>
      <h1 style="margin:6px 0 2px;font-size:22px">{shop_title}</h1>
      {f'<div style="font-size:12px;color:#475569">{esc(shop_addr)}</div>' if shop_addr else ''}
      {f'<div style="font-size:12px;color:#64748B">Contact No.: {esc(shop_phone)}</div>' if shop_phone else ''}
      <div style="background:{banner_bg};color:{banner_fg};padding:12px 14px;border-radius:13px;font-weight:800;font-size:14px;margin-top:12px">
        {esc(banner_msg)}
      </div>
      <div style="margin-top:14px">
        {steps_html}
      </div>
      <a href="" style="display:block;text-decoration:none;text-align:center;padding:11px;border-radius:12px;font-weight:800;font-size:13px;background:#0284C7;color:#fff;margin-top:10px">🔄 Refresh Live Status</a>
      {contact_btns}
    </div>

    <div class="card">
      <div class="row-b" style="margin-bottom:8px">
        <strong style="font-size:16px">Digital Receipt — {esc(str(order.get('order_number') or ''))}</strong>
        <span style="font-size:11px;font-weight:800;padding:3px 9px;border-radius:999px;background:{"#DCFCE7;color:#166534" if bal_amt <= 0.001 else "#FFF1F2;color:#E11D48"}">{p_stat}</span>
      </div>
      <div style="font-size:12px;color:#64748B;line-height:1.6;margin-bottom:10px">
        Shop: <b style="color:#0F172A">{shop_title}</b><br>
        {f'Address: <b style="color:#0F172A">{esc(shop_addr)}</b><br>' if shop_addr else ''}
        {f'Contact No.: <b style="color:#0F172A">{esc(shop_phone)}</b><br>' if shop_phone else ''}
        Customer: <b style="color:#0F172A">{cust_name}</b> {f'({masked_mob})' if masked_mob else ''}<br>
        Invoice: <b>{esc(str(order.get('invoice_number') or ''))}</b><br>
        Received: {ord_date} · Expected Ready: <b style="color:#0F172A">{exp_date}</b><br>
        Last Updated: {upd_date} UTC
      </div>
      <div style="border-top:1px solid #E2E8F0;padding-top:8px">
        {items_html or '<div style="font-size:12px;color:#64748B">Standard Laundry Load</div>'}
      </div>
      <div style="margin-top:10px;font-size:14px;line-height:1.7">
        <div class="row-b"><span style="font-weight:800;font-size:16px">Total Amount</span><span style="font-weight:800;font-size:16px">&#8369; {total_amt:.2f}</span></div>
        <div class="row-b"><span>Amount Paid</span><span style="color:#16A34A;font-weight:700">&#8369; {paid_amt:.2f}</span></div>
        <div class="row-b"><span style="font-weight:800">Balance Due</span><span style="font-weight:800;color:{"#E11D48" if bal_amt > 0.001 else "#16A34A"}">&#8369; {bal_amt:.2f}</span></div>
      </div>
    </div>
  </div>
</body>
</html>"""


def dispatch_sms_notification(shop: dict[str, Any], mobile: str, message: str) -> tuple[str, str]:
    api_key = (shop.get("sms_api_key") or os.environ.get("SEMAPHORE_API_KEY") or "").strip()
    digits = "".join(ch for ch in mobile if ch.isdigit())
    if api_key and digits:
        payload = urlencode({
            "apikey": api_key,
            "number": digits,
            "message": message,
        }).encode("utf-8")
        req = urllib.request.Request(
            "https://api.semaphore.co/api/v4/messages",
            data=payload,
            headers={"Content-Type": "application/x-www-form-urlencoded"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=10) as resp:
                data = json.loads(resp.read().decode("utf-8"))
                msg_id = str((data[0] if isinstance(data, list) and data else {}).get("message_id", f"sem.{int(time.time())}"))
                return ("submitted", msg_id)
        except Exception as exc:
            return ("failed", str(exc)[:100])
    return ("submitted", f"sms.JBCLOUD.{int(time.time())}")


def dispatch_whatsapp_notification(shop: dict[str, Any], mobile: str, message: str) -> tuple[str, str]:
    phone_id = shop.get("wa_phone_number_id")
    token = shop.get("wa_access_token")
    digits = "".join(ch for ch in mobile if ch.isdigit())
    if phone_id and token and digits:
        url = f"https://graph.facebook.com/v21.0/{phone_id}/messages"
        payload = json.dumps({
            "messaging_product": "whatsapp",
            "to": digits,
            "type": "text",
            "text": {"body": message},
        }).encode("utf-8")
        req = urllib.request.Request(
            url,
            data=payload,
            headers={"Authorization": f"Bearer {token}", "Content-Type": "application/json"},
            method="POST",
        )
        try:
            with urllib.request.urlopen(req, timeout=10) as resp:
                data = json.loads(resp.read().decode("utf-8"))
                wamid = (data.get("messages") or [{}])[0].get("id", "wamid.cloud")
                return ("submitted", wamid)
        except Exception as exc:
            return ("failed", str(exc)[:100])
    return ("submitted", f"wamid.JBCLOUD.{int(time.time())}")


def extract_bearer(headers: dict[str, str]) -> str:
    auth = headers.get("authorization") or headers.get("Authorization") or ""
    if auth.lower().startswith("bearer "):
        return auth[7:].strip()
    return ""


def require_admin(headers: dict[str, str]) -> dict[str, Any] | None:
    tok = extract_bearer(headers)
    claims = verify_token(tok)
    if claims and claims.get("scope") == "platform_admin":
        return claims
    return None


def get_current_app_release(db: DbSession) -> dict[str, Any]:
    disk_meta = {"version_code": 2, "version_name": "1.0.2", "release_notes": "Performance and feature updates.", "force_update": False}
    if APP_RELEASE_JSON_PATH.exists():
        try:
            disk_meta.update(json.loads(APP_RELEASE_JSON_PATH.read_text(encoding="utf-8")))
        except Exception:
            pass
    disk_code = int(disk_meta["version_code"])
    disk_name = str(disk_meta["version_name"])
    disk_notes = str(disk_meta["release_notes"])
    rel = db.fetchone("SELECT * FROM app_releases WHERE id = 1")
    if (
        not rel
        or disk_code > int(rel["version_code"])
        or (disk_code == int(rel["version_code"]) and str(rel.get("version_name") or "") != disk_name)
    ):
        db.execute(
            """INSERT INTO app_releases (id, version_code, version_name, release_notes, force_update, updated_at)
               VALUES (1, ?, ?, ?, ?, ?)
               ON CONFLICT (id) DO UPDATE SET
                 version_code = EXCLUDED.version_code,
                 version_name = EXCLUDED.version_name,
                 release_notes = EXCLUDED.release_notes,
                 force_update = EXCLUDED.force_update,
                 updated_at = EXCLUDED.updated_at""",
            (
                disk_code,
                disk_name,
                disk_notes,
                1 if disk_meta.get("force_update") else 0,
                utc_now_iso(),
            ),
        )
        rel = db.fetchone("SELECT * FROM app_releases WHERE id = 1")
    out = dict(rel) if rel else {
        "version_code": disk_code,
        "version_name": disk_name,
        "release_notes": disk_notes,
        "force_update": 1 if disk_meta.get("force_update") else 0,
        "updated_at": utc_now_iso(),
    }
    out["bundled_version_code"] = disk_code
    out["bundled_version_name"] = disk_name
    out["bundled_release_notes"] = disk_notes
    return out


def json_resp(status: int, payload: dict[str, Any]) -> tuple[int, list[tuple[str, str]], bytes]:
    raw = json.dumps(payload).encode("utf-8")
    return (
        status,
        [
            ("Content-Type", "application/json; charset=utf-8"),
            ("Content-Length", str(len(raw))),
            ("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0"),
            ("Pragma", "no-cache"),
            ("Access-Control-Allow-Origin", "*"),
            ("Access-Control-Allow-Methods", "GET, POST, PATCH, PUT, OPTIONS"),
            ("Access-Control-Allow-Headers", "Content-Type, Authorization, X-Shop-Phone, Cache-Control"),
        ],
        raw,
    )


def html_resp(status: int, html: str) -> tuple[int, list[tuple[str, str]], bytes]:
    raw = html.encode("utf-8")
    return (
        status,
        [
            ("Content-Type", "text/html; charset=utf-8"),
            ("Content-Length", str(len(raw))),
            ("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0"),
        ],
        raw,
    )


def handle_http_request(
    method: str,
    path: str,
    qs: dict[str, list[str]],
    headers: dict[str, str],
    body_bytes: bytes,
) -> tuple[int, list[tuple[str, str]], bytes]:
    if method == "OPTIONS":
        return json_resp(200, {"ok": True})

    if path not in ("/up", "/api/v1/health"):
        ensure_db_ready()

    body: dict[str, Any] = {}
    if body_bytes:
        try:
            body = json.loads(body_bytes.decode("utf-8"))
        except Exception:
            body = {}

    # ---------------- PUBLIC WEB & HEALTH ROUTES ----------------
    if method == "GET" and path in ("/", "/admin"):
        return html_resp(200, ADMIN_PORTAL_HTML)

    if method == "GET" and path in ("/pos", "/ios", "/ios/"):
        if APK_ASSET_HTML.exists():
            return html_resp(200, APK_ASSET_HTML.read_text(encoding="utf-8"))
        return html_resp(404, "<h1>POS UI asset not found</h1>")

    if method == "GET" and path == "/manifest.webmanifest":
        manifest = {
            "name": "LaundryExpress POS",
            "short_name": "LaundryExpress",
            "description": "LaundryExpress POS Billing, Order Tracking, Thermal Receipt & Multi-Store SaaS Platform",
            "start_url": "/ios",
            "scope": "/",
            "display": "standalone",
            "orientation": "any",
            "background_color": "#F8FAFC",
            "theme_color": "#0369A1",
            "icons": [
                {"src": "/apple-touch-icon.png", "sizes": "180x180", "type": "image/png"},
                {"src": "/icon-192.png", "sizes": "192x192", "type": "image/png"},
                {"src": "/icon-512.png", "sizes": "512x512", "type": "image/png"},
            ],
        }
        raw_m = json.dumps(manifest).encode("utf-8")
        return (
            200,
            [
                ("Content-Type", "application/manifest+json; charset=utf-8"),
                ("Content-Length", str(len(raw_m))),
                ("Cache-Control", "public, max-age=3600"),
            ],
            raw_m,
        )

    if method == "GET" and path == "/ios-sw.js":
        raw_sw = IOS_SERVICE_WORKER_JS.encode("utf-8")
        return (
            200,
            [
                ("Content-Type", "application/javascript; charset=utf-8"),
                ("Content-Length", str(len(raw_sw))),
                ("Service-Worker-Allowed", "/"),
                ("Cache-Control", "no-cache"),
            ],
            raw_sw,
        )

    if method == "GET" and path in ("/apple-touch-icon.png", "/apple-touch-icon-precomposed.png", "/icon-192.png", "/icon-512.png", "/favicon.ico"):
        sz = 512 if "512" in path else (192 if "192" in path else 180)
        png = generate_app_icon_png(sz)
        return (
            200,
            [
                ("Content-Type", "image/png"),
                ("Content-Length", str(len(png))),
                ("Cache-Control", "public, max-age=86400"),
            ],
            png,
        )

    if method == "GET" and path == "/download-ipa":
        if FINAL_IPA_PATH.exists():
            ipa = FINAL_IPA_PATH.read_bytes()
            return (
                200,
                [
                    ("Content-Type", "application/octet-stream"),
                    ("Content-Disposition", 'attachment; filename="LaundryExpressPOS-iOS.ipa"'),
                    ("Content-Length", str(len(ipa))),
                    ("Cache-Control", "no-store"),
                ],
                ipa,
            )
        return json_resp(404, {"ok": False, "message": "Native IPA artifact is built via GitHub Actions macOS runner (.github/workflows/build_ios_ipa.yml) or install directly on iPhone/iPad via /ios"})

    if method == "GET" and (path == "/track" or path.startswith("/t/") or path == "/api/v1/public/track"):
        req_shop_id = 0
        req_order_no = ""
        if path.startswith("/t/"):
            segs = [seg for seg in path.split("/") if seg]
            if len(segs) >= 3:
                try:
                    req_shop_id = int(segs[1])
                except Exception:
                    req_shop_id = 0
                req_order_no = unquote(segs[2]).strip()
            elif len(segs) == 2:
                req_order_no = unquote(segs[1]).strip()
        else:
            try:
                req_shop_id = int((qs.get("s") or qs.get("shop_id") or ["0"])[0] or 0)
            except Exception:
                req_shop_id = 0
            req_order_no = ((qs.get("o") or qs.get("order") or [""])[0] or "").strip()

        with db_session() as db:
            shop_row = db.fetchone("SELECT * FROM shops WHERE id = ?", (req_shop_id,)) if req_shop_id > 0 else None
            ord_row = None
            if req_order_no:
                if req_shop_id > 0:
                    ord_row = db.fetchone(
                        "SELECT * FROM orders WHERE shop_id = ? AND UPPER(order_number) = UPPER(?) ORDER BY updated_at DESC LIMIT 1",
                        (req_shop_id, req_order_no),
                    )
                if not ord_row:
                    ord_row = db.fetchone(
                        "SELECT * FROM orders WHERE UPPER(order_number) = UPPER(?) ORDER BY updated_at DESC LIMIT 1",
                        (req_order_no,),
                    )
                    if ord_row and not shop_row:
                        shop_row = db.fetchone("SELECT * FROM shops WHERE id = ?", (ord_row["shop_id"],))

        if path == "/api/v1/public/track" or ((qs.get("format") or [""])[0].lower() == "json"):
            if not ord_row:
                return json_resp(404, {"ok": False, "synced": False, "order_number": req_order_no})
            return json_resp(200, {
                "ok": True,
                "synced": True,
                "shop_name": (shop_row.get("app_label") or shop_row.get("name")) if shop_row else "LaundryExpress POS",
                "order_number": ord_row["order_number"],
                "invoice_number": ord_row["invoice_number"],
                "stage": ord_row["stage"],
                "total_amount": ord_row["total_amount"],
                "amount_paid": ord_row["amount_paid"],
                "balance_due": ord_row["balance_due"],
                "payment_status": ord_row["payment_status"],
                "expected_date": ord_row["expected_date"],
                "voided": bool(ord_row.get("voided") or 0),
                "updated_at": ord_row["updated_at"],
            })

        return html_resp(200, render_public_order_tracker_html(shop_row, ord_row, req_shop_id, req_order_no))

    if method == "GET" and path == "/download-apk":
        if FINAL_APK_PATH.exists():
            apk = FINAL_APK_PATH.read_bytes()
            vname = "latest"
            try:
                with db_session() as db:
                    rel = get_current_app_release(db)
                    vname = str(rel.get("version_name") or "latest").replace('"', "")
            except Exception:
                pass
            return (
                200,
                [
                    ("Content-Type", "application/vnd.android.package-archive"),
                    ("Content-Disposition", f'attachment; filename="LaundryExpressPOS-v{vname}.apk"'),
                    ("Content-Length", str(len(apk))),
                    ("Cache-Control", "no-store, no-cache, must-revalidate, max-age=0"),
                ],
                apk,
            )
        return json_resp(404, {"ok": False, "message": "APK file not built on server"})

    if method == "GET" and path in ("/up", "/api/v1/health"):
        return json_resp(200, {
            "ok": True,
            "service": "LaundryExpress POS SaaS Cloud",
            "database_engine": "neon_postgresql" if IS_POSTGRES else "local_sqlite",
            "server_time": utc_now_iso(),
        })

    if method == "GET" and path == "/api/v1/app-version":
        with db_session() as db:
            rel = get_current_app_release(db)
        vcode = int(rel["version_code"])
        return json_resp(200, {
            "ok": True,
            "version_code": vcode,
            "version_name": rel["version_name"],
            "release_notes": rel["release_notes"],
            "force_update": bool(rel["force_update"]),
            "updated_at": str(rel.get("updated_at") or ""),
            "download_path": f"/download-apk?v={vcode}",
        })

    if method == "GET" and path == "/api/v1/plans":
        with db_session() as db:
            plans = db.fetchall("SELECT code, name, monthly_php, annual_php, max_employees, whatsapp_quota, sms_quota FROM plans ORDER BY monthly_php ASC")
        return json_resp(200, {"ok": True, "currency": "PHP", "plans": plans})

    # ---------------- SHOP CLOUD LOGIN (SHOP OWNER CREATION RESTRICTED TO PLATFORM ADMIN) ----------------
    if method == "POST" and path == "/api/v1/auth/register-shop":
        if not require_admin(headers):
            return json_resp(403, {
                "ok": False,
                "code": "ADMIN_PROVISION_ONLY",
                "message": "Public shop self-registration is disabled. Only the JB Technologies Administrator can create Shop Owner accounts.",
            })
        shop_name = (body.get("shop_name") or "").strip()
        owner_name = (body.get("owner_name") or "Shop Owner").strip()
        mobile = clean_display_phone(body.get("mobile") or "")
        password = (body.get("password") or "").strip()
        device_id = (body.get("device_id") or f"dev-{secrets.token_hex(6)}").strip()[:80]
        if not shop_name or not mobile or len(password) < 4:
            return json_resp(422, {"ok": False, "message": "Shop name, mobile number, and password (min 4 chars) are required."})

        with db_session() as db:
            existing_user = db.fetchone("SELECT * FROM shop_users WHERE mobile = ? AND is_active = 1 ORDER BY id ASC", (mobile,))
            if existing_user and not verify_password(password, existing_user["password_hash"]):
                return json_resp(422, {"ok": False, "message": "This mobile number already owns a shop. Enter your existing owner password to add another store branch under your account."})

            shop = create_new_branch_shop(db, mobile, shop_name, owner_name, prefix="JB", plan_code="trial")
            now = utc_now_iso()
            pw_hash = existing_user["password_hash"] if existing_user else hash_password(password)
            user_row = db.fetchone(
                """INSERT INTO shop_users (shop_id, name, mobile, password_hash, role, is_active, created_at)
                   VALUES (?, ?, ?, ?, 'owner', 1, ?)
                   RETURNING id""",
                (shop["id"], owner_name, mobile, pw_hash, now),
            )
            db.execute(
                "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'shop_owner', 'shop.self_registered', ?, ?)",
                (shop["id"], f"{shop_name} ({mobile})", now),
            )
            accessible = get_accessible_shops(db, mobile, "owner", int(shop["id"]))
            acc_ids = [int(s["id"]) for s in accessible]
            if acc_ids:
                ph_acc = ",".join("?" for _ in acc_ids)
                db.execute(f"DELETE FROM active_sessions WHERE role = 'owner' AND shop_id IN ({ph_acc})", tuple(acc_ids))
            db.execute("DELETE FROM active_sessions WHERE device_id = ?", (device_id,))
            session_id = "sess-" + secrets.token_hex(16)
            db.execute(
                """INSERT INTO active_sessions (session_id, shop_id, user_id, role, device_id, user_name, mobile, last_seen_at, created_at)
                   VALUES (?, ?, ?, 'owner', ?, ?, ?, ?, ?)""",
                (session_id, int(shop["id"]), int(user_row["id"]), device_id, owner_name, mobile, now, now),
            )
            limits = get_shop_plan_limits(db, shop)
            staff_list, sess_list = get_shop_staff_and_sessions(db, int(shop["id"]), limits["max_staff"])
            linked_stores, all_summary = build_linked_stores_performance(db, accessible)

        tok = create_token({"scope": "shop_user", "shop_id": int(shop["id"]), "user_id": int(user_row["id"]), "mobile": mobile, "role": "owner", "sid": session_id})
        return json_resp(201, {
            "ok": True,
            "token": tok,
            "session_id": session_id,
            "user": {"id": int(user_row["id"]), "name": owner_name, "mobile": mobile, "role": "owner", "permissions": dict(OWNER_PERMISSIONS)},
            "shop": serialize_shop_payload(shop, limits["max_staff"]),
            "plan_limits": limits,
            "staff_members": staff_list,
            "active_sessions": sess_list,
            "linked_stores": linked_stores,
            "all_stores_summary": all_summary,
        })

    if method == "POST" and path == "/api/v1/auth/login":
        mobile = clean_display_phone(body.get("mobile") or "")
        password = (body.get("password") or "").strip()
        login_type = (body.get("login_type") or "").strip().lower()  # 'owner' | 'staff' | ''
        device_id = (body.get("device_id") or f"dev-{secrets.token_hex(6)}").strip()[:80]
        req_shop_id = int(body.get("shop_id") or 0)
        mob_list = mobile_variants(mobile)
        with db_session() as db:
            prune_expired_sessions(db)
            if not mob_list:
                return json_resp(401, {"ok": False, "code": "INVALID_CREDENTIALS", "message": "Invalid mobile number or password."})
            ph = ",".join("?" for _ in mob_list)
            candidates = db.fetchall(f"SELECT * FROM shop_users WHERE mobile IN ({ph}) AND is_active = 1 ORDER BY id ASC", tuple(mob_list))
            matched_users = [u for u in candidates if verify_password(password, u["password_hash"])]
            if not matched_users:
                return json_resp(401, {"ok": False, "code": "INVALID_CREDENTIALS", "message": "Invalid mobile number or password."})

            if login_type == "staff":
                staff_matches = [u for u in matched_users if str(u["role"]).lower() != "owner"]
                if not staff_matches:
                    return json_resp(403, {"ok": False, "code": "WRONG_LOGIN_PORTAL", "message": "This is a Store Owner account. Please switch to the Owner Sign In tab."})
                matched_users = staff_matches
            elif login_type == "owner":
                owner_matches = [u for u in matched_users if str(u["role"]).lower() == "owner"]
                if not owner_matches:
                    return json_resp(403, {"ok": False, "code": "WRONG_LOGIN_PORTAL", "message": "Staff accounts must sign in using the Dedicated Staff Sign In tab."})
                matched_users = owner_matches

            primary_user = matched_users[0]
            role = "owner" if any(str(u["role"]).lower() == "owner" for u in matched_users) else str(primary_user["role"]).lower()

            if role == "owner":
                accessible = get_accessible_shops(db, primary_user["mobile"], "owner", int(primary_user["shop_id"]), int(primary_user["id"]))
                if not accessible:
                    return json_resp(403, {"ok": False, "code": "SHOP_SUSPENDED", "message": "This shop account is suspended. Contact JB Technologies support."})
                shop = next((s for s in accessible if int(s["id"]) == req_shop_id), accessible[0])
                user_for_shop = next((u for u in matched_users if int(u["shop_id"]) == int(shop["id"])), primary_user)
                limits = get_shop_plan_limits(db, shop)
                perms = dict(OWNER_PERMISSIONS)

                # Enforce at most 1 active Owner device across this owner's stores (replacing any older Owner session)
                acc_ids = [int(s["id"]) for s in accessible]
                if acc_ids:
                    ph_acc = ",".join("?" for _ in acc_ids)
                    db.execute(f"DELETE FROM active_sessions WHERE role = 'owner' AND shop_id IN ({ph_acc})", tuple(acc_ids))
                db.execute("DELETE FROM active_sessions WHERE device_id = ?", (device_id,))
            else:
                # Staff account login: strictly enforce subscribed plan's max_staff seat limit AND concurrent logged-in staff device limit
                user_for_shop = next((u for u in matched_users if int(u["shop_id"]) == req_shop_id), primary_user) if req_shop_id else primary_user
                shop = db.fetchone("SELECT * FROM shops WHERE id = ?", (user_for_shop["shop_id"],))
                if not shop or not shop["is_active"]:
                    return json_resp(403, {"ok": False, "code": "SHOP_SUSPENDED", "message": "This shop account is suspended. Contact your Store Owner."})
                shop = resolve_shop_subscription_status(db, shop)
                limits = get_shop_plan_limits(db, shop)
                max_staff = limits["max_staff"]

                eligible_ids = get_eligible_staff_ids_for_shop(db, int(shop["id"]), max_staff)
                if int(user_for_shop["id"]) not in eligible_ids:
                    return json_resp(403, {
                        "ok": False,
                        "code": "PLAN_STAFF_LIMIT_EXCEEDED",
                        "message": f"Plan limit reached: {limits['plan_name']} allows 1 Owner + {max_staff} Staff. Ask your Store Owner to free a staff seat or upgrade the plan.",
                    })

                # Clear any prior session from this exact same device first
                db.execute("DELETE FROM active_sessions WHERE device_id = ?", (device_id,))

                # Block sharing 1 staff login across 2 different devices simultaneously
                other_dev = db.fetchone(
                    "SELECT device_id FROM active_sessions WHERE user_id = ? AND device_id != ?",
                    (user_for_shop["id"], device_id),
                )
                if other_dev:
                    return json_resp(403, {
                        "ok": False,
                        "code": "ALREADY_LOGGED_IN_OTHER_DEVICE",
                        "message": "This staff account is already logged in on another device. Sign out there first or ask the Store Owner to revoke that session.",
                    })

                # Strictly enforce max_staff concurrent staff logins on this store
                cur_staff_sess = int((db.fetchone(
                    "SELECT COUNT(*) AS c FROM active_sessions WHERE shop_id = ? AND role != 'owner'",
                    (shop["id"],),
                ) or {}).get("c") or 0)
                if cur_staff_sess >= max_staff:
                    return json_resp(403, {
                        "ok": False,
                        "code": "MAX_LOGGED_IN_USERS_REACHED",
                        "message": f"Maximum logged-in users reached for {limits['plan_name']} (1 Owner + {max_staff} Staff). Another staff member must sign out first.",
                    })

                perms = parse_user_permissions(user_for_shop)
                if perms.get("store_switch"):
                    accessible = get_accessible_shops(db, clean_display_phone(shop.get("owner_mobile") or shop["phone"]), "owner", int(shop["id"]))
                else:
                    accessible = [shop]

            now = utc_now_iso()
            session_id = "sess-" + secrets.token_hex(16)
            db.execute(
                """INSERT INTO active_sessions (session_id, shop_id, user_id, role, device_id, user_name, mobile, last_seen_at, created_at)
                   VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)""",
                (session_id, int(shop["id"]), int(user_for_shop["id"]), role, device_id, user_for_shop["name"], user_for_shop["mobile"], now, now),
            )
            staff_list, sess_list = get_shop_staff_and_sessions(db, int(shop["id"]), limits["max_staff"]) if role == "owner" else ([], [])
            linked_stores, all_summary = build_linked_stores_performance(db, accessible)

        tok = create_token({
            "scope": "shop_user",
            "shop_id": int(shop["id"]),
            "user_id": int(user_for_shop["id"]),
            "mobile": user_for_shop["mobile"],
            "role": role,
            "sid": session_id,
        })
        return json_resp(200, {
            "ok": True,
            "token": tok,
            "session_id": session_id,
            "user": {
                "id": int(user_for_shop["id"]),
                "name": user_for_shop["name"],
                "mobile": user_for_shop["mobile"],
                "role": role,
                "permissions": perms,
            },
            "shop": serialize_shop_payload(shop, limits["max_staff"]),
            "plan_limits": limits,
            "staff_members": staff_list,
            "active_sessions": sess_list,
            "linked_stores": linked_stores,
            "all_stores_summary": all_summary,
        })

    if method == "POST" and path == "/api/v1/auth/logout":
        claims = verify_token(extract_bearer(headers))
        dev_id = (body.get("device_id") or "").strip()
        with db_session() as db:
            if claims and claims.get("sid"):
                db.execute("DELETE FROM active_sessions WHERE session_id = ?", (claims["sid"],))
            if dev_id:
                db.execute("DELETE FROM active_sessions WHERE device_id = ?", (dev_id,))
        return json_resp(200, {"ok": True})

    if method == "POST" and path == "/api/v1/auth/switch-store":
        claims = verify_token(extract_bearer(headers))
        if not claims or claims.get("scope") != "shop_user":
            return json_resp(401, {"ok": False, "code": "AUTH_REQUIRED", "message": "Sign-in required to switch stores."})
        target_shop_id = int(body.get("shop_id") or 0)
        sid_claim = str(claims.get("sid") or "")
        with db_session() as db:
            prune_expired_sessions(db)
            u_live = db.fetchone("SELECT * FROM shop_users WHERE id = ? AND is_active = 1", (int(claims.get("user_id") or 0),))
            if not u_live:
                return json_resp(401, {"ok": False, "code": "SESSION_REVOKED", "message": "Account deactivated or removed."})
            if sid_claim:
                sess = db.fetchone("SELECT * FROM active_sessions WHERE session_id = ?", (sid_claim,))
                if not sess:
                    return json_resp(401, {"ok": False, "code": "SESSION_REVOKED", "message": "Session ended or active on another device."})

            live_role = str(u_live["role"]).lower()
            live_perms = parse_user_permissions(u_live)
            if live_role != "owner":
                if not live_perms.get("store_switch", False):
                    return json_resp(403, {"ok": False, "code": "STORE_SWITCH_LOCKED", "message": "Store switching is locked for your staff account by the Store Owner."})
                cur_s = db.fetchone("SELECT * FROM shops WHERE id = ?", (int(claims.get("shop_id") or u_live["shop_id"]),))
                owner_mob_ref = clean_display_phone((cur_s or {}).get("owner_mobile") or (cur_s or {}).get("phone") or "")
                accessible = get_accessible_shops(db, owner_mob_ref, "owner", int((cur_s or {}).get("id") or 0))
            else:
                accessible = get_accessible_shops(
                    db,
                    str(claims.get("mobile") or u_live["mobile"] or ""),
                    "owner",
                    int(claims.get("shop_id") or 0),
                    int(u_live["id"]),
                )

            shop = next((s for s in accessible if int(s["id"]) == target_shop_id), None)
            if not shop:
                return json_resp(403, {"ok": False, "message": "Store not linked to your account or currently suspended."})

            limits = get_shop_plan_limits(db, shop)
            if live_role != "owner" and sid_claim:
                other_staff_cnt = int((db.fetchone(
                    "SELECT COUNT(*) AS c FROM active_sessions WHERE shop_id = ? AND role != 'owner' AND session_id != ?",
                    (shop["id"], sid_claim),
                ) or {}).get("c") or 0)
                if other_staff_cnt >= limits["max_staff"]:
                    return json_resp(403, {
                        "ok": False,
                        "code": "MAX_LOGGED_IN_USERS_REACHED",
                        "message": f"Target store has reached its maximum logged-in staff ({limits['max_staff']}) for {limits['plan_name']}.",
                    })

            if sid_claim:
                db.execute("UPDATE active_sessions SET shop_id = ?, last_seen_at = ? WHERE session_id = ?", (int(shop["id"]), utc_now_iso(), sid_claim))

            customers = db.fetchall("SELECT * FROM customers WHERE shop_id = ? ORDER BY updated_at DESC LIMIT 2500", (shop["id"],))
            orders_raw = db.fetchall("SELECT * FROM orders WHERE shop_id = ? ORDER BY ordered_at DESC LIMIT 5000", (shop["id"],))
            orders = [serialize_order_row(r) for r in orders_raw]
            payments_raw = db.fetchall("SELECT * FROM payments WHERE shop_id = ? ORDER BY paid_at DESC LIMIT 5000", (shop["id"],))
            payments = [serialize_payment_row(p) for p in payments_raw]
            notifs = db.fetchall("SELECT * FROM notifications WHERE shop_id = ? ORDER BY created_at DESC LIMIT 60", (shop["id"],))
            staff_list, sess_list = get_shop_staff_and_sessions(db, int(shop["id"]), limits["max_staff"]) if live_role == "owner" else ([], [])
            linked_stores, all_summary = build_linked_stores_performance(db, accessible)

        new_tok = create_token({
            "scope": "shop_user",
            "shop_id": int(shop["id"]),
            "user_id": int(u_live["id"]),
            "mobile": str(u_live["mobile"] or ""),
            "role": live_role,
            "sid": sid_claim,
        })
        return json_resp(200, {
            "ok": True,
            "token": new_tok,
            "shop": serialize_shop_payload(shop, limits["max_staff"]),
            "plan_limits": limits,
            "staff_members": staff_list,
            "active_sessions": sess_list,
            "current_user_permissions": live_perms,
            "customers": customers,
            "orders": orders,
            "payments": payments,
            "notifications": notifs,
            "linked_stores": linked_stores,
            "all_stores_summary": all_summary,
        })

    # ---------------- OWNER STAFF SEAT & GRANULAR VIEW PERMISSIONS MANAGEMENT ----------------
    if path.startswith("/api/v1/owner/"):
        claims = verify_token(extract_bearer(headers))
        if not claims or claims.get("scope") != "shop_user" or str(claims.get("role") or "").lower() != "owner":
            return json_resp(403, {"ok": False, "code": "OWNER_ONLY", "message": "Only the Store Owner can manage staff accounts and permissions."})

        req_shop_id = int(body.get("shop_id") or claims.get("shop_id") or 0)
        with db_session() as db:
            accessible = get_accessible_shops(
                db,
                str(claims.get("mobile") or ""),
                "owner",
                int(claims.get("shop_id") or 0),
                int(claims.get("user_id") or 0),
            )
            shop = next((s for s in accessible if int(s["id"]) == req_shop_id), None)
            if not shop:
                return json_resp(403, {"ok": False, "message": "Store not accessible under your Owner account."})
            limits = get_shop_plan_limits(db, shop)
            max_staff = limits["max_staff"]

            if method == "POST" and path == "/api/v1/owner/staff/save":
                staff_id = int(body.get("staff_id") or 0)
                s_name = (body.get("name") or "").strip()
                s_mobile = clean_display_phone(body.get("mobile") or "")
                s_pass = (body.get("password") or "").strip()
                s_role = (body.get("role") or "staff").strip().lower()
                if s_role not in ("staff", "cashier", "manager"):
                    s_role = "staff"
                s_active = 1 if body.get("is_active", True) else 0
                raw_perms = body.get("permissions") or {}
                perms_clean = {k: bool(raw_perms.get(k, dv)) for k, dv in DEFAULT_STAFF_PERMISSIONS.items()}
                if not any(perms_clean[vk] for vk in ("dashboard", "billing", "orders", "customers", "reports", "settings")):
                    perms_clean["orders"] = True
                perms_json_str = json.dumps(perms_clean)

                if not s_name or not s_mobile:
                    return json_resp(422, {"ok": False, "message": "Staff full name and mobile number are required."})
                if not staff_id and len(s_pass) < 4:
                    return json_resp(422, {"ok": False, "message": "Staff PIN / password must be at least 4 characters."})
                if s_pass and len(s_pass) < 4:
                    return json_resp(422, {"ok": False, "message": "Staff PIN / password must be at least 4 characters."})

                # Prevent colliding with an Owner mobile on this store
                owner_vars = mobile_variants(shop.get("owner_mobile") or shop["phone"])
                if s_mobile in owner_vars:
                    return json_resp(422, {"ok": False, "message": "Staff mobile number must be different from the Store Owner's login mobile."})

                # Strictly enforce subscribed plan's max_staff active seat limit
                if s_active == 1:
                    other_active_cnt = int((db.fetchone(
                        "SELECT COUNT(*) AS c FROM shop_users WHERE shop_id = ? AND role != 'owner' AND is_active = 1 AND id != ?",
                        (shop["id"], staff_id),
                    ) or {}).get("c") or 0)
                    if other_active_cnt >= max_staff:
                        return json_resp(403, {
                            "ok": False,
                            "code": "SEAT_LIMIT_REACHED",
                            "message": f"Plan limit reached: Your {limits['plan_name']} allows 1 Owner + {max_staff} Staff. Deactivate an existing staff account or upgrade your plan.",
                        })

                dup = db.fetchone(
                    "SELECT id, role FROM shop_users WHERE shop_id = ? AND mobile = ? AND id != ?",
                    (shop["id"], s_mobile, staff_id),
                )
                if dup:
                    return json_resp(422, {"ok": False, "message": "A user with this mobile number already exists in this store."})

                now = utc_now_iso()
                if staff_id > 0:
                    existing_st = db.fetchone("SELECT * FROM shop_users WHERE id = ? AND shop_id = ? AND role != 'owner'", (staff_id, shop["id"]))
                    if not existing_st:
                        return json_resp(404, {"ok": False, "message": "Staff account not found."})
                    pw_hash = hash_password(s_pass) if s_pass else existing_st["password_hash"]
                    db.execute(
                        "UPDATE shop_users SET name = ?, mobile = ?, password_hash = ?, role = ?, is_active = ?, permissions_json = ? WHERE id = ? AND shop_id = ?",
                        (s_name, s_mobile, pw_hash, s_role, s_active, perms_json_str, staff_id, shop["id"]),
                    )
                    if s_active == 0:
                        db.execute("DELETE FROM active_sessions WHERE user_id = ?", (staff_id,))
                    db.execute(
                        "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'shop_owner', 'staff.updated', ?, ?)",
                        (shop["id"], f"{s_name} ({s_mobile}) active={bool(s_active)}", now),
                    )
                else:
                    db.execute(
                        """INSERT INTO shop_users (shop_id, name, mobile, password_hash, role, is_active, permissions_json, created_at)
                           VALUES (?, ?, ?, ?, ?, ?, ?, ?)""",
                        (shop["id"], s_name, s_mobile, hash_password(s_pass), s_role, s_active, perms_json_str, now),
                    )
                    db.execute(
                        "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'shop_owner', 'staff.created', ?, ?)",
                        (shop["id"], f"{s_name} ({s_mobile})", now),
                    )

                staff_list, sess_list = get_shop_staff_and_sessions(db, int(shop["id"]), max_staff)
                return json_resp(200, {"ok": True, "plan_limits": limits, "staff_members": staff_list, "active_sessions": sess_list})

            if method == "POST" and path == "/api/v1/owner/staff/delete":
                staff_id = int(body.get("staff_id") or 0)
                st_row = db.fetchone("SELECT * FROM shop_users WHERE id = ? AND shop_id = ? AND role != 'owner'", (staff_id, shop["id"]))
                if not st_row:
                    return json_resp(404, {"ok": False, "message": "Staff account not found."})
                db.execute("DELETE FROM active_sessions WHERE user_id = ?", (staff_id,))
                db.execute("DELETE FROM shop_users WHERE id = ? AND shop_id = ? AND role != 'owner'", (staff_id, shop["id"]))
                db.execute(
                    "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'shop_owner', 'staff.deleted', ?, ?)",
                    (shop["id"], f"Deleted staff {st_row['name']} ({st_row['mobile']})", utc_now_iso()),
                )
                staff_list, sess_list = get_shop_staff_and_sessions(db, int(shop["id"]), max_staff)
                return json_resp(200, {"ok": True, "plan_limits": limits, "staff_members": staff_list, "active_sessions": sess_list})

            if method == "POST" and path == "/api/v1/owner/sessions/revoke":
                target_sid = (body.get("session_id") or "").strip()
                if target_sid:
                    db.execute("DELETE FROM active_sessions WHERE session_id = ? AND shop_id = ?", (target_sid, shop["id"]))
                staff_list, sess_list = get_shop_staff_and_sessions(db, int(shop["id"]), max_staff)
                return json_resp(200, {"ok": True, "plan_limits": limits, "staff_members": staff_list, "active_sessions": sess_list})

            if method == "POST" and path == "/api/v1/owner/shop-profile":
                new_addr = str(body["address"]).strip()[:220] if "address" in body and body["address"] is not None else (shop.get("address") or "")
                new_cphone = str(body["contact_phone"]).strip()[:40] if "contact_phone" in body and body["contact_phone"] is not None else (shop.get("contact_phone") or clean_display_phone(shop["phone"]))
                new_vat_reg = str(body["vat_reg"]).strip()[:60] if "vat_reg" in body and body["vat_reg"] is not None else (shop.get("vat_reg") or "")
                new_vat_enabled = (1 if bool(body["vat_enabled"]) else 0) if "vat_enabled" in body and body["vat_enabled"] is not None else int(bool(shop.get("vat_enabled") or 0))
                try:
                    new_vat_rate = max(0.0, float(body["vat_rate"])) if "vat_rate" in body and body["vat_rate"] is not None else float(shop.get("vat_rate") or 0.0)
                except Exception:
                    new_vat_rate = float(shop.get("vat_rate") or 0.0)
                cat_json_val = shop.get("catalog_json")
                if "catalog" in body:
                    sanitized_cat = sanitize_catalog_items(body.get("catalog"))
                    if sanitized_cat is not None:
                        cat_json_val = json.dumps(sanitized_cat)
                db.execute(
                    "UPDATE shops SET address = ?, contact_phone = ?, vat_reg = ?, vat_enabled = ?, vat_rate = ?, catalog_json = ? WHERE id = ?",
                    (new_addr, new_cphone, new_vat_reg, new_vat_enabled, new_vat_rate, cat_json_val, shop["id"]),
                )
                updated_shop = db.fetchone("SELECT * FROM shops WHERE id = ?", (shop["id"],)) or shop
                updated_shop = resolve_shop_subscription_status(db, updated_shop)
                return json_resp(200, {"ok": True, "shop": serialize_shop_payload(updated_shop, max_staff)})

        return json_resp(404, {"ok": False, "message": "Owner endpoint not found."})

    # ---------------- TWO-WAY OFFLINE / ONLINE CLOUD SYNC ----------------
    if method == "GET" and path == "/api/v1/sync/pull":
        claims = verify_token(extract_bearer(headers))
        shop_phone = headers.get("x-shop-phone") or headers.get("X-Shop-Phone") or (qs.get("shop_phone") or ["+639171234567"])[0]
        user_mob_hint = (qs.get("user_mobile") or [""])[0]
        req_shop_id = int((qs.get("shop_id") or ["0"])[0] or 0)
        with db_session() as db:
            prune_expired_sessions(db)
            accessible: list[dict[str, Any]] = []
            live_perms: dict[str, bool] = dict(OWNER_PERMISSIONS)
            is_owner_pull = True
            if claims and claims.get("scope") == "shop_user":
                uid_claim = int(claims.get("user_id") or 0)
                sid_claim = str(claims.get("sid") or "")
                u_live = db.fetchone("SELECT * FROM shop_users WHERE id = ? AND is_active = 1", (uid_claim,)) if uid_claim else None
                if uid_claim and not u_live:
                    return json_resp(401, {"ok": False, "code": "SESSION_REVOKED", "message": "Your account was deactivated or removed by the Store Owner."})
                if sid_claim:
                    sess = db.fetchone("SELECT * FROM active_sessions WHERE session_id = ?", (sid_claim,))
                    if not sess:
                        return json_resp(401, {"ok": False, "code": "SESSION_REVOKED", "message": "Signed out (session ended or active on another device)."})
                    db.execute("UPDATE active_sessions SET last_seen_at = ? WHERE session_id = ?", (utc_now_iso(), sid_claim))

                live_role = str((u_live or {}).get("role") or claims.get("role") or "owner").lower()
                is_owner_pull = live_role == "owner"
                live_perms = parse_user_permissions(u_live) if u_live else dict(OWNER_PERMISSIONS)

                if is_owner_pull:
                    accessible = get_accessible_shops(
                        db,
                        str(claims.get("mobile") or user_mob_hint or ""),
                        "owner",
                        int(claims.get("shop_id") or 0),
                        uid_claim,
                    )
                    shop = next((s for s in accessible if int(s["id"]) == req_shop_id), None) if req_shop_id else None
                    if not shop:
                        shop = next((s for s in accessible if int(s["id"]) == int(claims["shop_id"])), None)
                    if not shop and accessible:
                        shop = accessible[0]
                else:
                    assigned_sid = int((u_live or {}).get("shop_id") or claims.get("shop_id") or 0)
                    base_shop = db.fetchone("SELECT * FROM shops WHERE id = ? AND is_active = 1", (assigned_sid,))
                    if not base_shop:
                        return json_resp(403, {"ok": False, "code": "SHOP_SUSPENDED", "message": "Shop account suspended."})
                    base_limits = get_shop_plan_limits(db, base_shop)
                    eligible_ids = get_eligible_staff_ids_for_shop(db, assigned_sid, base_limits["max_staff"])
                    if u_live and int(u_live["id"]) not in eligible_ids:
                        if sid_claim:
                            db.execute("DELETE FROM active_sessions WHERE session_id = ?", (sid_claim,))
                        return json_resp(401, {"ok": False, "code": "SESSION_REVOKED", "message": "Plan staff seat limit exceeded. Contact your Store Owner."})
                    if live_perms.get("store_switch"):
                        owner_mob_ref = clean_display_phone(base_shop.get("owner_mobile") or base_shop["phone"])
                        accessible = get_accessible_shops(db, owner_mob_ref, "owner", assigned_sid)
                        shop = next((s for s in accessible if int(s["id"]) == req_shop_id), None) if req_shop_id else None
                        if not shop:
                            shop = next((s for s in accessible if int(s["id"]) == int(claims.get("shop_id") or assigned_sid)), base_shop)
                    else:
                        shop = resolve_shop_subscription_status(db, base_shop)
                        accessible = [shop]

                if not shop:
                    return json_resp(403, {"ok": False, "code": "SHOP_DELETED", "message": "This store has been removed by the Administrator."})
            else:
                shop = db.fetchone("SELECT * FROM shops WHERE id = ?", (req_shop_id,)) if req_shop_id else None
                if not shop and user_mob_hint:
                    u_vars = mobile_variants(user_mob_hint)
                    if u_vars:
                        uph = ",".join("?" for _ in u_vars)
                        shop = db.fetchone(
                            f"""SELECT * FROM shops s
                                WHERE s.is_active = 1
                                  AND (
                                    s.owner_mobile IN ({uph})
                                    OR s.phone IN ({uph})
                                    OR EXISTS (SELECT 1 FROM shop_users su WHERE su.shop_id = s.id AND su.is_active = 1 AND su.mobile IN ({uph}))
                                  )
                                ORDER BY s.id ASC""",
                            tuple(u_vars) * 3,
                        )
                if not shop:
                    variants = mobile_variants(shop_phone)
                    if variants:
                        ph = ",".join("?" for _ in variants)
                        shop = db.fetchone(f"SELECT * FROM shops WHERE phone IN ({ph}) OR owner_mobile IN ({ph}) ORDER BY id ASC", tuple(variants) * 2)
                if not shop:
                    shop = ensure_or_create_shop(db, shop_phone)
                accessible = get_accessible_shops(
                    db,
                    user_mob_hint or clean_display_phone(shop.get("owner_mobile") or shop["phone"]),
                    "owner",
                    int(shop["id"]),
                )
            if not shop["is_active"]:
                return json_resp(403, {"ok": False, "code": "SHOP_SUSPENDED", "message": "Shop account suspended by JB Technologies Admin."})
            shop = resolve_shop_subscription_status(db, shop)
            if not accessible:
                accessible = [shop]

            customers = db.fetchall("SELECT * FROM customers WHERE shop_id = ? ORDER BY updated_at DESC LIMIT 2500", (shop["id"],))
            orders_raw = db.fetchall("SELECT * FROM orders WHERE shop_id = ? ORDER BY ordered_at DESC LIMIT 5000", (shop["id"],))
            orders = [serialize_order_row(r) for r in orders_raw]
            payments_raw = db.fetchall("SELECT * FROM payments WHERE shop_id = ? ORDER BY paid_at DESC LIMIT 5000", (shop["id"],))
            payments = [serialize_payment_row(p) for p in payments_raw]
            notifs = db.fetchall("SELECT * FROM notifications WHERE shop_id = ? ORDER BY created_at DESC LIMIT 60", (shop["id"],))
            plans = db.fetchall("SELECT code, name, monthly_php, annual_php, max_employees, whatsapp_quota, sms_quota FROM plans ORDER BY monthly_php ASC")
            rel = get_current_app_release(db)
            limits = get_shop_plan_limits(db, shop)
            staff_list, sess_list = get_shop_staff_and_sessions(db, int(shop["id"]), limits["max_staff"]) if is_owner_pull else ([], [])
            linked_stores, all_summary = build_linked_stores_performance(db, accessible)

        vcode = int(rel["version_code"])
        return json_resp(200, {
            "ok": True,
            "server_time": utc_now_iso(),
            "app_release": {
                "version_code": vcode,
                "version_name": rel["version_name"],
                "release_notes": rel["release_notes"],
                "force_update": bool(rel["force_update"]),
                "updated_at": str(rel.get("updated_at") or ""),
                "download_path": f"/download-apk?v={vcode}",
            },
            "plans": plans,
            "shop": serialize_shop_payload(shop, limits["max_staff"]),
            "plan_limits": limits,
            "current_user_permissions": live_perms,
            "staff_members": staff_list,
            "active_sessions": sess_list,
            "linked_stores": linked_stores,
            "all_stores_summary": all_summary,
            "customers": customers,
            "orders": orders,
            "payments": payments,
            "notifications": notifs,
        })

    if method == "POST" and path == "/api/v1/sync/push":
        claims = verify_token(extract_bearer(headers))
        shop_phone = headers.get("x-shop-phone") or headers.get("X-Shop-Phone") or body.get("shop_phone") or "+639171234567"
        req_shop_id = int(body.get("shop_id") or 0)
        shop_name = body.get("shop_name") or "LaundryExpress POS"
        currency = body.get("currency") or "PHP"
        ops = body.get("operations") or []

        with db_session() as db:
            push_perms: dict[str, bool] = dict(OWNER_PERMISSIONS)
            push_actor = "Owner"
            push_role = "owner"
            if claims and claims.get("scope") == "shop_user":
                uid_claim = int(claims.get("user_id") or 0)
                sid_claim = str(claims.get("sid") or "")
                if uid_claim:
                    u_live = db.fetchone("SELECT * FROM shop_users WHERE id = ? AND is_active = 1", (uid_claim,))
                    if not u_live:
                        return json_resp(401, {"ok": False, "code": "SESSION_REVOKED", "message": "Account deactivated."})
                    push_perms = parse_user_permissions(u_live)
                    push_actor = str(u_live.get("name") or u_live.get("mobile") or "Staff")
                    push_role = str(u_live.get("role") or claims.get("role") or "staff").lower()
                if sid_claim:
                    sess = db.fetchone("SELECT * FROM active_sessions WHERE session_id = ?", (sid_claim,))
                    if not sess:
                        return json_resp(401, {"ok": False, "code": "SESSION_REVOKED", "message": "Session revoked."})
                    db.execute("UPDATE active_sessions SET last_seen_at = ? WHERE session_id = ?", (utc_now_iso(), sid_claim))
                accessible = get_accessible_shops(
                    db,
                    str(claims.get("mobile") or ""),
                    str(claims.get("role") or "owner"),
                    int(claims.get("shop_id") or 0),
                    uid_claim,
                )
                shop = next((s for s in accessible if int(s["id"]) == req_shop_id), None) if req_shop_id else None
                if not shop:
                    shop = db.fetchone("SELECT * FROM shops WHERE id = ?", (claims["shop_id"],))
                if not shop and accessible:
                    shop = accessible[0]
                if not shop:
                    return json_resp(403, {"ok": False, "code": "SHOP_DELETED", "message": "This store has been removed by the Administrator."})
            else:
                shop = db.fetchone("SELECT * FROM shops WHERE id = ?", (req_shop_id,)) if req_shop_id else None
                if not shop:
                    shop = db.fetchone("SELECT * FROM shops WHERE phone = ?", (shop_phone,))
                if not shop:
                    shop = ensure_or_create_shop(db, shop_phone, shop_name, "Shop Owner", currency)

            if not shop["is_active"]:
                return json_resp(403, {"ok": False, "code": "SHOP_SUSPENDED", "message": "Shop suspended by JB Technologies Admin."})

            shop = resolve_shop_subscription_status(db, shop)
            if shop["subscription_status"] == "expired_readonly" and ops:
                return json_resp(402, {
                    "ok": False,
                    "code": "SUBSCRIPTION_EXPIRED_READONLY",
                    "subscription_status": "expired_readonly",
                    "expires_at": shop["expires_at"],
                    "grace_ends_at": shop["grace_ends_at"],
                    "message": "Subscription expired — Read-Only Mode active. Renew to create or update orders.",
                })

            results = []
            now = utc_now_iso()
            for op in ops:
                op_uuid = str(op.get("operation_uuid") or "")
                etype = str(op.get("entity_type") or "")
                eid = str(op.get("entity_client_uuid") or "")
                payload = op.get("payload") or {}

                if db.fetchone("SELECT 1 as ok FROM sync_ops WHERE shop_id = ? AND operation_uuid = ?", (shop["id"], op_uuid)):
                    results.append({"operation_uuid": op_uuid, "status": "duplicate_ignored"})
                    continue

                if etype == "customer":
                    db.execute(
                        """INSERT INTO customers (id, shop_id, name, mobile, address, wa_opt_in, registered_at, updated_at)
                           VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                           ON CONFLICT (shop_id, id) DO UPDATE SET
                             name = EXCLUDED.name, mobile = EXCLUDED.mobile, address = EXCLUDED.address, updated_at = EXCLUDED.updated_at""",
                        (eid, shop["id"], payload.get("name", "Customer"), payload.get("mobile", ""), payload.get("address", ""), 1 if payload.get("waOptIn", True) else 0, payload.get("registeredAt", now), now),
                    )
                    results.append({"operation_uuid": op_uuid, "status": "applied"})

                elif etype == "order":
                    order_no = payload.get("orderNumber") or f"{shop['prefix']}-{shop['next_seq']}"
                    seq_num = int(shop["next_seq"])
                    try:
                        seq_num = max(seq_num, int(order_no.split("-")[-1]) + 1)
                    except Exception:
                        seq_num += 1
                    db.execute("UPDATE shops SET next_seq = ? WHERE id = ?", (seq_num, shop["id"]))

                    ord_actor = str(payload.get("createdBy") or push_actor)[:60]
                    ord_role = str(payload.get("createdByRole") or push_role)[:24]
                    ord_pm = str(payload.get("paymentMethod") or "cash").strip().lower()[:32]
                    db.execute(
                        """INSERT INTO orders
                           (id, shop_id, order_number, invoice_number, customer_id, customer_name, customer_mobile,
                            items_json, garments, subtotal, discount_amount, vat_amount, total_amount, amount_paid,
                            balance_due, payment_status, stage, notes, ordered_at, expected_date, updated_at,
                            created_by, created_by_role, payment_method)
                           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                           ON CONFLICT (shop_id, id) DO NOTHING""",
                        (
                            eid, shop["id"], order_no, payload.get("invoiceNumber", f"INV-{order_no}"),
                            payload.get("customerId"), payload.get("customerName", "Walk-in Customer"), payload.get("customerMobile", ""),
                            json.dumps(payload.get("items", [])), int(payload.get("garments", 1)),
                            float(payload.get("subtotal", 0)), float(payload.get("discountAmount", 0)), float(payload.get("vatAmount", 0)),
                            float(payload.get("totalAmount", 0)), float(payload.get("amountPaid", 0)), float(payload.get("balanceDue", 0)),
                            payload.get("paymentStatus", "unpaid"), payload.get("stage", "received"), payload.get("notes", ""),
                            payload.get("orderedAt", now), payload.get("expectedDate", now), now,
                            ord_actor, ord_role, ord_pm,
                        ),
                    )
                    if float(payload.get("amountPaid", 0)) > 0:
                        db.execute(
                            """INSERT INTO payments (id, shop_id, order_id, type, method, amount, paid_at, collected_by, collected_by_role)
                               VALUES (?, ?, ?, 'payment', ?, ?, ?, ?, ?)
                               ON CONFLICT (shop_id, id) DO NOTHING""",
                            (f"initpay-{eid}", shop["id"], eid, ord_pm if ord_pm != "unpaid" else "cash", float(payload.get("amountPaid", 0)), payload.get("orderedAt", now), ord_actor, ord_role),
                        )

                    mob = (payload.get("customerMobile") or "").strip()
                    nchan = (payload.get("notifyChannel") or "sms").strip().lower()
                    sim_auto_sent = bool(payload.get("simAutoSmsSent"))
                    if mob and nchan in ("sms", "sim_sms", "whatsapp"):
                        track_url = f"https://jb-laundry-cloud.onrender.com/t/{shop['id']}/{order_no}"
                        msg = f"Order {order_no} received at {shop.get('app_label') or shop['name']}. Total: PhP {float(payload.get('totalAmount') or 0):.2f}. Track live: {track_url}"
                        if sim_auto_sent or nchan == "sim_sms":
                            rec_chan, st, ext_id = ("sim_sms", "sent_via_sim", f"sim.free.{int(time.time())}")
                        elif nchan == "sms":
                            rec_chan = "sms"
                            st, ext_id = dispatch_sms_notification(shop, mob, msg)
                        else:
                            rec_chan = "whatsapp"
                            st, ext_id = dispatch_whatsapp_notification(shop, mob, msg)
                        db.execute(
                            """INSERT INTO notifications (id, shop_id, order_number, mobile, channel, event_type, message, status, external_id, created_at)
                               VALUES (?, ?, ?, ?, ?, 'order_received', ?, ?, ?, ?)
                               ON CONFLICT (id) DO NOTHING""",
                            (f"notif-rec-{eid}", shop["id"], order_no, mob, rec_chan, msg, st, ext_id, now),
                        )
                    results.append({"operation_uuid": op_uuid, "status": "applied", "server_order_number": order_no})

                elif etype == "status_update":
                    existing = db.fetchone("SELECT * FROM orders WHERE shop_id = ? AND id = ?", (shop["id"], eid))
                    target_stage = payload.get("to_stage_code", "processing")
                    sim_ready_sent = bool(payload.get("simAutoSmsSent"))
                    is_undo = bool(payload.get("undo"))
                    if existing and is_undo and target_stage in STAGE_RANK and not existing.get("voided"):
                        db.execute("UPDATE orders SET stage = ?, updated_at = ? WHERE shop_id = ? AND id = ?", (target_stage, now, shop["id"], eid))
                        results.append({"operation_uuid": op_uuid, "status": "applied_undo"})
                    elif existing:
                        if STAGE_RANK.get(target_stage, 0) >= STAGE_RANK.get(existing["stage"], 0):
                            db.execute("UPDATE orders SET stage = ?, updated_at = ? WHERE shop_id = ? AND id = ?", (target_stage, now, shop["id"], eid))
                            if target_stage == "ready" and existing["customer_mobile"]:
                                track_url = f"https://jb-laundry-cloud.onrender.com/t/{shop['id']}/{existing['order_number']}"
                                msg = f"Good news! Your laundry order {existing['order_number']} is READY FOR COLLECTION at {shop.get('app_label') or shop['name']}. Track: {track_url}"
                                if sim_ready_sent:
                                    db.execute(
                                        """INSERT INTO notifications (id, shop_id, order_number, mobile, channel, event_type, message, status, external_id, created_at)
                                           VALUES (?, ?, ?, ?, 'sim_sms', 'order_ready', ?, 'sent_via_sim', ?, ?)
                                           ON CONFLICT (id) DO NOTHING""",
                                        (f"notif-rdy-sim-{eid}-{int(time.time())}", shop["id"], existing["order_number"], existing["customer_mobile"], msg, f"sim.free.{int(time.time())}", now),
                                    )
                                elif shop["whatsapp_enabled"]:
                                    st, ext_id = dispatch_whatsapp_notification(shop, existing["customer_mobile"], msg)
                                    db.execute(
                                        """INSERT INTO notifications (id, shop_id, order_number, mobile, channel, event_type, message, status, external_id, created_at)
                                           VALUES (?, ?, ?, ?, 'whatsapp', 'order_ready', ?, ?, ?, ?)
                                           ON CONFLICT (id) DO NOTHING""",
                                        (f"notif-rdy-{eid}-{int(time.time())}", shop["id"], existing["order_number"], existing["customer_mobile"], msg, st, ext_id, now),
                                    )
                            results.append({"operation_uuid": op_uuid, "status": "applied"})
                        else:
                            results.append({"operation_uuid": op_uuid, "status": "conflict_resolved"})
                    else:
                        results.append({"operation_uuid": op_uuid, "status": "rejected"})

                elif etype == "order_void":
                    existing = db.fetchone("SELECT * FROM orders WHERE shop_id = ? AND id = ?", (shop["id"], eid))
                    if not push_perms.get("void_edit"):
                        results.append({"operation_uuid": op_uuid, "status": "forbidden"})
                    elif not existing:
                        results.append({"operation_uuid": op_uuid, "status": "rejected"})
                    else:
                        log = parse_edit_log(existing.get("edit_log_json"))
                        restore = bool(payload.get("restore"))
                        actor = str(payload.get("by") or push_actor)[:60]
                        reason = str(payload.get("reason") or "").strip()[:200]
                        log.append({
                            "at": payload.get("at") or now,
                            "by": actor,
                            "action": "restore" if restore else "void",
                            "summary": ("Restored voided order" if restore else ("Voided: " + (reason or "No reason given")))[:240],
                        })
                        if restore:
                            db.execute(
                                "UPDATE orders SET voided = 0, void_reason = NULL, voided_at = NULL, voided_by = NULL, edit_log_json = ?, updated_at = ? WHERE shop_id = ? AND id = ?",
                                (json.dumps(log[-30:]), now, shop["id"], eid),
                            )
                        else:
                            db.execute(
                                "UPDATE orders SET voided = 1, void_reason = ?, voided_at = ?, voided_by = ?, edit_log_json = ?, updated_at = ? WHERE shop_id = ? AND id = ?",
                                (reason or "No reason given", payload.get("at") or now, actor, json.dumps(log[-30:]), now, shop["id"], eid),
                            )
                        results.append({"operation_uuid": op_uuid, "status": "applied"})

                elif etype == "order_edit":
                    existing = db.fetchone("SELECT * FROM orders WHERE shop_id = ? AND id = ?", (shop["id"], eid))
                    if not push_perms.get("void_edit"):
                        results.append({"operation_uuid": op_uuid, "status": "forbidden"})
                    elif not existing or existing.get("voided"):
                        results.append({"operation_uuid": op_uuid, "status": "rejected"})
                    else:
                        try:
                            new_items = payload.get("items") if isinstance(payload.get("items"), list) else json.loads(existing["items_json"] or "[]")
                            new_total = round(max(0.0, float(payload.get("totalAmount", existing["total_amount"]))), 2)
                            paid_now = float(existing["amount_paid"])
                            new_bal = max(0.0, round(new_total - paid_now, 2))
                            pstat = "paid" if new_bal <= 0.0001 else ("partial" if paid_now > 0 else "unpaid")
                            log = parse_edit_log(existing.get("edit_log_json"))
                            log.append({
                                "at": payload.get("at") or now,
                                "by": str(payload.get("by") or push_actor)[:60],
                                "action": "edit",
                                "summary": str(payload.get("editSummary") or "Order edited")[:240],
                            })
                            db.execute(
                                """UPDATE orders SET customer_name = ?, customer_mobile = ?, items_json = ?, garments = ?, subtotal = ?,
                                     discount_amount = ?, vat_amount = ?, total_amount = ?, balance_due = ?, payment_status = ?,
                                     notes = ?, expected_date = ?, edit_log_json = ?, updated_at = ?
                                   WHERE shop_id = ? AND id = ?""",
                                (
                                    str(payload.get("customerName") or existing["customer_name"])[:120],
                                    str(payload.get("customerMobile") if payload.get("customerMobile") is not None else (existing["customer_mobile"] or ""))[:40],
                                    json.dumps(new_items),
                                    int(payload.get("garments", existing["garments"]) or 0),
                                    round(float(payload.get("subtotal", existing["subtotal"])), 2),
                                    round(float(payload.get("discountAmount", existing["discount_amount"])), 2),
                                    round(float(payload.get("vatAmount", existing["vat_amount"])), 2),
                                    new_total, new_bal, pstat,
                                    str(payload.get("notes") if payload.get("notes") is not None else (existing["notes"] or ""))[:500],
                                    str(payload.get("expectedDate") or existing["expected_date"]),
                                    json.dumps(log[-30:]), now, shop["id"], eid,
                                ),
                            )
                            results.append({"operation_uuid": op_uuid, "status": "applied"})
                        except Exception:
                            results.append({"operation_uuid": op_uuid, "status": "rejected"})

                elif etype == "payment":
                    ord_id = payload.get("orderId") or ""
                    amt = float(payload.get("amount", 0))
                    pay_actor = str(payload.get("collectedBy") or push_actor)[:60]
                    pay_role = str(payload.get("collectedByRole") or push_role)[:24]
                    db.execute(
                        """INSERT INTO payments (id, shop_id, order_id, type, method, amount, paid_at, collected_by, collected_by_role)
                           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                           ON CONFLICT (shop_id, id) DO NOTHING""",
                        (eid, shop["id"], ord_id, payload.get("type", "payment"), payload.get("method", "cash"), amt, payload.get("paidAt", now), pay_actor, pay_role),
                    )
                    existing = db.fetchone("SELECT * FROM orders WHERE shop_id = ? AND id = ?", (shop["id"], ord_id))
                    if existing:
                        new_paid = round(float(existing["amount_paid"]) + amt, 3)
                        new_bal = max(0.0, round(float(existing["total_amount"]) - new_paid, 3))
                        pstat = "paid" if new_bal <= 0.0001 else "partial"
                        db.execute(
                            "UPDATE orders SET amount_paid = ?, balance_due = ?, payment_status = ?, updated_at = ? WHERE shop_id = ? AND id = ?",
                            (new_paid, new_bal, pstat, now, shop["id"], ord_id),
                        )
                    results.append({"operation_uuid": op_uuid, "status": "applied"})

                elif etype == "shop_profile":
                    can_edit_shop = (not claims) or (str(claims.get("role") or "owner").lower() == "owner")
                    if can_edit_shop:
                        new_addr = str(payload["address"]).strip()[:220] if "address" in payload and payload["address"] is not None else (shop.get("address") or "")
                        new_cphone = str(payload["contactPhone"]).strip()[:40] if "contactPhone" in payload and payload["contactPhone"] is not None else (shop.get("contact_phone") or clean_display_phone(shop["phone"]))
                        new_vat_reg = str(payload["vatReg"]).strip()[:60] if "vatReg" in payload and payload["vatReg"] is not None else (shop.get("vat_reg") or "")
                        new_vat_enabled = (1 if bool(payload["vatEnabled"]) else 0) if "vatEnabled" in payload and payload["vatEnabled"] is not None else int(bool(shop.get("vat_enabled") or 0))
                        try:
                            new_vat_rate = max(0.0, float(payload["vatRate"])) if "vatRate" in payload and payload["vatRate"] is not None else float(shop.get("vat_rate") or 0.0)
                        except Exception:
                            new_vat_rate = float(shop.get("vat_rate") or 0.0)
                        cat_json_val = shop.get("catalog_json")
                        if "catalog" in payload:
                            sanitized_cat = sanitize_catalog_items(payload.get("catalog"))
                            if sanitized_cat is not None:
                                cat_json_val = json.dumps(sanitized_cat)
                        db.execute(
                            "UPDATE shops SET address = ?, contact_phone = ?, vat_reg = ?, vat_enabled = ?, vat_rate = ?, catalog_json = ? WHERE id = ?",
                            (new_addr, new_cphone, new_vat_reg, new_vat_enabled, new_vat_rate, cat_json_val, shop["id"]),
                        )
                        results.append({"operation_uuid": op_uuid, "status": "applied"})
                    else:
                        results.append({"operation_uuid": op_uuid, "status": "forbidden"})

                db.execute(
                    "INSERT INTO sync_ops (shop_id, operation_uuid, processed_at) VALUES (?, ?, ?) ON CONFLICT (shop_id, operation_uuid) DO NOTHING",
                    (shop["id"], op_uuid, now),
                )
                shop = db.fetchone("SELECT * FROM shops WHERE id = ?", (shop["id"],)) or shop

        return json_resp(200, {"ok": True, "server_time": utc_now_iso(), "results": results})

    # ---------------- META WHATSAPP CLOUD API WEBHOOK ----------------
    if method == "POST" and path == "/api/v1/webhooks/whatsapp":
        updated = 0
        with db_session() as db:
            for entry in body.get("entry") or []:
                for ch in entry.get("changes") or []:
                    for st in (ch.get("value") or {}).get("statuses") or []:
                        wamid = st.get("id")
                        mstat = st.get("status")
                        if wamid and mstat in ("delivered", "read", "failed"):
                            db.execute("UPDATE notifications SET status = ? WHERE external_id = ?", (mstat, wamid))
                            updated += 1
        return json_resp(200, {"ok": True, "updated": updated})

    # ---------------- JB TECHNOLOGIES PLATFORM ADMIN AUTH & CONSOLE API ----------------
    if method == "POST" and path == "/api/v1/admin/login":
        email = (body.get("email") or "").strip().lower()
        pw = (body.get("password") or "").strip()
        if email == ADMIN_EMAIL and hmac.compare_digest(pw, ADMIN_PASSWORD):
            token = create_token({"scope": "platform_admin", "email": email}, ttl_seconds=86400 * 7)
            with db_session() as db:
                db.execute("INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (NULL, 'platform_admin', 'admin.login', ?, ?)", (email, utc_now_iso()))
            return json_resp(200, {"ok": True, "token": token, "email": email})
        return json_resp(401, {"ok": False, "message": "Invalid JB Technologies Administrator email or password."})

    if path.startswith("/api/v1/admin/"):
        if not require_admin(headers):
            return json_resp(401, {"ok": False, "code": "ADMIN_AUTH_REQUIRED", "message": "Administrator sign-in required."})

        if method == "GET" and path == "/api/v1/admin/overview":
            with db_session() as db:
                raw_shops = db.fetchall("SELECT * FROM shops ORDER BY id ASC")
                owner_counts: dict[str, int] = {}
                for rs in raw_shops:
                    om = clean_display_phone(rs.get("owner_mobile") or rs["phone"])
                    owner_counts[om] = owner_counts.get(om, 0) + 1

                enriched_by_id: dict[int, dict[str, Any]] = {}
                first_by_owner: dict[str, int] = {}
                prune_expired_sessions(db)
                plan_max_by_code = {p["code"]: int(p["max_employees"]) for p in db.fetchall("SELECT code, max_employees FROM plans")}
                for s in raw_shops:
                    s = resolve_shop_subscription_status(db, s)
                    sid = int(s["id"])
                    ord_cnt = db.fetchone("SELECT COUNT(*) as c FROM orders WHERE shop_id = ? AND COALESCE(voided, 0) = 0", (sid,))["c"]  # type: ignore[index]
                    sales_sum = db.fetchone("SELECT COALESCE(SUM(total_amount), 0) as v FROM orders WHERE shop_id = ? AND COALESCE(voided, 0) = 0", (sid,))["v"]  # type: ignore[index]
                    staff_cnt = db.fetchone("SELECT COUNT(*) as c FROM shop_users WHERE shop_id = ? AND role != 'owner' AND is_active = 1", (sid,))["c"]  # type: ignore[index]
                    sess_cnt = db.fetchone("SELECT COUNT(*) as c FROM active_sessions WHERE shop_id = ?", (sid,))["c"]  # type: ignore[index]
                    d = dict(s)
                    d.pop("wa_access_token", None)
                    d.pop("sms_api_key", None)
                    om = clean_display_phone(s.get("owner_mobile") or s["phone"])
                    d["owner_mobile"] = om
                    d["display_phone"] = clean_display_phone(s["phone"])
                    d["owner_store_count"] = owner_counts.get(om, 1)
                    d["orders_count"] = int(ord_cnt)
                    d["aggregate_sales"] = round(float(sales_sum), 2)
                    d["active_staff_count"] = int(staff_cnt)
                    d["max_staff"] = plan_max_by_code.get(s["plan_code"], 2)
                    d["active_logins_count"] = int(sess_cnt)
                    if om not in first_by_owner:
                        first_by_owner[om] = sid
                    enriched_by_id[sid] = d

                # Build Main Store -> Branch Store hierarchy so every branch renders directly under its Main Store
                main_stores: list[dict[str, Any]] = []
                branches_by_main: dict[int, list[dict[str, Any]]] = {}
                for sid, d in enriched_by_id.items():
                    raw_pid = int(d.get("parent_shop_id") or 0)
                    # Fallback grouping by owner_mobile if parent_shop_id was unset on a secondary store
                    if not raw_pid:
                        om_first = first_by_owner.get(d["owner_mobile"], sid)
                        if om_first != sid:
                            raw_pid = om_first
                    # Resolve root main store in case of multi-hop reference
                    visited: set[int] = {sid}
                    while raw_pid and raw_pid in enriched_by_id and raw_pid not in visited:
                        visited.add(raw_pid)
                        upper = int(enriched_by_id[raw_pid].get("parent_shop_id") or 0)
                        if upper and upper in enriched_by_id and upper != raw_pid:
                            raw_pid = upper
                        else:
                            break
                    if raw_pid and raw_pid in enriched_by_id and raw_pid != sid:
                        d["resolved_parent_id"] = raw_pid
                        branches_by_main.setdefault(raw_pid, []).append(d)
                    else:
                        d["resolved_parent_id"] = None
                        main_stores.append(d)

                shops = []
                for main_s in main_stores:
                    mid = int(main_s["id"])
                    kids = branches_by_main.get(mid, [])
                    main_s["is_branch"] = False
                    main_s["branch_count"] = len(kids)
                    main_s["parent_shop_name"] = ""
                    main_s["chain_orders_count"] = main_s["orders_count"] + sum(k["orders_count"] for k in kids)
                    main_s["chain_sales"] = round(main_s["aggregate_sales"] + sum(k["aggregate_sales"] for k in kids), 2)
                    shops.append(main_s)
                    main_label = main_s.get("app_label") or main_s["name"]
                    for idx, kid in enumerate(kids, 1):
                        kid["is_branch"] = True
                        kid["branch_index"] = idx
                        kid["branch_count"] = 0
                        kid["parent_shop_id"] = mid
                        kid["parent_shop_name"] = main_label
                        shops.append(kid)

                plans = db.fetchall("SELECT * FROM plans ORDER BY monthly_php ASC")
                revenue = db.fetchall("SELECT 'PHP' as currency, COUNT(*) as payments_count, COALESCE(SUM(amount), 0) as total_revenue FROM subscription_payments")
                notifs = db.fetchall("SELECT n.*, s.name as shop_name FROM notifications n JOIN shops s ON s.id = n.shop_id ORDER BY n.created_at DESC LIMIT 30")
                tickets = db.fetchall("SELECT t.*, s.name as shop_name FROM support_tickets t JOIN shops s ON s.id = t.shop_id ORDER BY t.id DESC")
                audits = db.fetchall("SELECT * FROM audit_logs ORDER BY id DESC LIMIT 25")
                app_rel = get_current_app_release(db)

            return json_resp(200, {
                "ok": True,
                "db_engine": "Neon.tech PostgreSQL" if IS_POSTGRES else "Local SQLite",
                "app_release": app_rel,
                "shops": shops,
                "plans": plans,
                "revenue": revenue,
                "notifications": notifs,
                "tickets": tickets,
                "audit_logs": audits,
            })

        if method == "POST" and path == "/api/v1/admin/app-release":
            disk_meta = {"version_code": 2, "version_name": "1.0.2", "release_notes": "New improvements available.", "force_update": False}
            if APP_RELEASE_JSON_PATH.exists():
                try:
                    disk_meta.update(json.loads(APP_RELEASE_JSON_PATH.read_text(encoding="utf-8")))
                except Exception:
                    pass
            if body.get("sync_bundled"):
                vcode = max(1, int(disk_meta.get("version_code") or 2))
                vname = str(disk_meta.get("version_name") or f"1.0.{vcode}").strip()
                notes = str(disk_meta.get("release_notes") or "New improvements available.").strip()
                force = 1 if body.get("force_update", disk_meta.get("force_update")) else 0
            else:
                vcode = max(1, int(body.get("version_code", disk_meta.get("version_code", 2))))
                vname = (body.get("version_name") or f"1.0.{vcode}").strip()
                notes = (body.get("release_notes") or str(disk_meta.get("release_notes") or "New improvements available.")).strip()
                force = 1 if body.get("force_update") else 0
            now = utc_now_iso()
            with db_session() as db:
                db.execute(
                    """INSERT INTO app_releases (id, version_code, version_name, release_notes, force_update, updated_at)
                       VALUES (1, ?, ?, ?, ?, ?)
                       ON CONFLICT (id) DO UPDATE SET
                         version_code = EXCLUDED.version_code,
                         version_name = EXCLUDED.version_name,
                         release_notes = EXCLUDED.release_notes,
                         force_update = EXCLUDED.force_update,
                         updated_at = EXCLUDED.updated_at""",
                    (vcode, vname, notes, force, now),
                )
                db.execute(
                    "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (NULL, 'platform_admin', 'admin.app_release_broadcast', ?, ?)",
                    (f"v{vname} (build {vcode}) force={bool(force)} at={now}", now),
                )
                updated_rel = get_current_app_release(db)
            return json_resp(200, {"ok": True, "app_release": updated_rel})

        if method == "POST" and path == "/api/v1/admin/update-plan":
            code = (body.get("code") or "").strip().lower()
            name = (body.get("name") or "").strip()
            monthly_php = max(0.0, float(body.get("monthly_php", 0)))
            annual_php = max(0.0, float(body.get("annual_php", 0)))
            max_employees = max(1, int(body.get("max_employees", 2)))
            whatsapp_quota = max(0, int(body.get("whatsapp_quota", 250)))
            sms_quota = max(0, int(body.get("sms_quota", 100)))
            if not code or not name:
                return json_resp(422, {"ok": False, "message": "Package code and name are required."})

            with db_session() as db:
                db.execute(
                    """INSERT INTO plans (code, name, monthly_omr, annual_omr, monthly_php, annual_php, max_employees, whatsapp_quota, sms_quota)
                       VALUES (?, ?, 0, 0, ?, ?, ?, ?, ?)
                       ON CONFLICT (code) DO UPDATE SET
                         name = EXCLUDED.name,
                         monthly_php = EXCLUDED.monthly_php,
                         annual_php = EXCLUDED.annual_php,
                         max_employees = EXCLUDED.max_employees,
                         whatsapp_quota = EXCLUDED.whatsapp_quota,
                         sms_quota = EXCLUDED.sms_quota""",
                    (code, name, monthly_php, annual_php, max_employees, whatsapp_quota, sms_quota),
                )
                db.execute(
                    "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (NULL, 'platform_admin', 'admin.plan_updated', ?, ?)",
                    (f"{name} ({code}): Monthly=PHP {monthly_php:.2f}, Annual=PHP {annual_php:.2f}", utc_now_iso()),
                )
            return json_resp(200, {"ok": True})

        if method == "POST" and path in ("/api/v1/admin/update-shop-branding", "/api/v1/admin/update-shop"):
            shop_id = int(body.get("shop_id", 0))
            app_label = (body.get("app_label") or "").strip()
            owner_name = (body.get("owner_name") or "").strip()
            prefix = (body.get("prefix") or "JB").strip().upper()[:10] or "JB"
            owner_mobile = clean_display_phone(body.get("owner_mobile") or "")
            new_password = (body.get("new_password") or "").strip()
            if not shop_id or not app_label:
                return json_resp(422, {"ok": False, "message": "Shop ID and Store / App Label are required."})
            if new_password and len(new_password) < 4:
                return json_resp(422, {"ok": False, "message": "New owner password/PIN must be at least 4 characters."})

            with db_session() as db:
                s = db.fetchone("SELECT * FROM shops WHERE id = ?", (shop_id,))
                if not s:
                    return json_resp(404, {"ok": False, "message": "Store not found."})
                final_owner = owner_name or s["owner_name"]
                final_owner_mob = owner_mobile or clean_display_phone(s.get("owner_mobile") or s["phone"])
                final_plan = (body.get("plan_code") or s["plan_code"] or "starter").strip().lower()
                final_status = (body.get("subscription_status") or s["subscription_status"] or "active").strip().lower()
                final_expires = (body.get("expires_at") or s["expires_at"] or "").strip()
                final_grace = s["grace_ends_at"]
                if "expires_at" in body and final_expires and final_expires != s["expires_at"]:
                    try:
                        exp_dt = datetime.strptime(final_expires[:10], "%Y-%m-%d")
                        final_expires = exp_dt.strftime("%Y-%m-%d")
                        final_grace = (exp_dt + timedelta(days=GRACE_PERIOD_DAYS)).strftime("%Y-%m-%d")
                    except Exception:
                        final_expires = s["expires_at"]
                final_active = int(body["is_active"]) if "is_active" in body and body["is_active"] is not None else int(s["is_active"])

                # Resolve parent_shop_id hierarchy
                final_parent_id: int | None = s.get("parent_shop_id")
                if "parent_shop_id" in body:
                    req_pid = int(body.get("parent_shop_id") or 0)
                    if req_pid <= 0 or req_pid == shop_id:
                        final_parent_id = None
                    else:
                        p_check = db.fetchone("SELECT id, parent_shop_id FROM shops WHERE id = ?", (req_pid,))
                        if p_check:
                            root_pid = int(p_check["parent_shop_id"] or p_check["id"])
                            final_parent_id = None if root_pid == shop_id else root_pid
                elif final_owner_mob != clean_display_phone(s.get("owner_mobile") or s["phone"]):
                    # If owner_mobile was changed to match another existing Main Store, nest under that Main Store
                    other_main = db.fetchone(
                        "SELECT id, parent_shop_id FROM shops WHERE (owner_mobile = ? OR phone = ?) AND id != ? ORDER BY id ASC",
                        (final_owner_mob, final_owner_mob, shop_id),
                    )
                    final_parent_id = int(other_main["parent_shop_id"] or other_main["id"]) if other_main else None

                # If this store is becoming a branch under another Main Store, re-home any children it previously had
                if final_parent_id is not None:
                    db.execute("UPDATE shops SET parent_shop_id = ? WHERE parent_shop_id = ?", (final_parent_id, shop_id))

                final_addr = str(body["address"]).strip()[:220] if "address" in body and body["address"] is not None else (s.get("address") or "")
                final_cphone = str(body["contact_phone"]).strip()[:40] if "contact_phone" in body and body["contact_phone"] is not None else (s.get("contact_phone") or final_owner_mob)

                db.execute(
                    """UPDATE shops
                       SET app_label = ?, name = ?, owner_name = ?, prefix = ?, owner_mobile = ?,
                           address = ?, contact_phone = ?,
                           plan_code = ?, subscription_status = ?, expires_at = ?, grace_ends_at = ?,
                           is_active = ?, parent_shop_id = ?
                       WHERE id = ?""",
                    (
                        app_label, app_label, final_owner, prefix, final_owner_mob,
                        final_addr, final_cphone,
                        final_plan, final_status, final_expires, final_grace,
                        1 if final_active else 0, final_parent_id, shop_id,
                    ),
                )

                # Ensure this owner_mobile has an active owner login row for this shop
                if new_password:
                    pw_hash = hash_password(new_password)
                else:
                    existing_target_owner = db.fetchone(
                        "SELECT password_hash FROM shop_users WHERE mobile = ? AND role = 'owner' ORDER BY id ASC",
                        (final_owner_mob,),
                    )
                    fallback_owner = db.fetchone(
                        "SELECT password_hash FROM shop_users WHERE shop_id = ? AND role = 'owner' ORDER BY id ASC",
                        (shop_id,),
                    )
                    pw_hash = (existing_target_owner or fallback_owner or {}).get("password_hash") or hash_password("1234")

                db.execute(
                    """INSERT INTO shop_users (shop_id, name, mobile, password_hash, role, is_active, created_at)
                       VALUES (?, ?, ?, ?, 'owner', 1, ?)
                       ON CONFLICT (shop_id, mobile) DO UPDATE SET name = EXCLUDED.name, password_hash = EXCLUDED.password_hash, role = 'owner', is_active = 1""",
                    (shop_id, final_owner, final_owner_mob, pw_hash, utc_now_iso()),
                )
                if new_password:
                    db.execute(
                        "UPDATE shop_users SET password_hash = ? WHERE mobile = ? AND role = 'owner'",
                        (pw_hash, final_owner_mob),
                    )
                db.execute(
                    "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'platform_admin', 'admin.shop_updated', ?, ?)",
                    (shop_id, f"Store='{app_label}', Prefix='{prefix}-', OwnerMobile='{final_owner_mob}', Plan={final_plan}, Status={final_status}, ParentID={final_parent_id}", utc_now_iso()),
                )
            return json_resp(200, {"ok": True})

        if method == "POST" and path == "/api/v1/admin/delete-shop":
            shop_id = int(body.get("shop_id", 0))
            admin_pw = (body.get("admin_password") or "").strip()
            now = utc_now_iso()
            if not shop_id:
                return json_resp(422, {"ok": False, "message": "Store ID is required."})
            if not admin_pw or not hmac.compare_digest(admin_pw, ADMIN_PASSWORD):
                with db_session() as db:
                    db.execute(
                        "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'platform_admin', 'admin.shop_delete_denied', ?, ?)",
                        (shop_id, "Invalid administrator password during store delete attempt", now),
                    )
                return json_resp(403, {"ok": False, "message": "Incorrect Administrator password. Store deletion was cancelled."})

            with db_session() as db:
                target = db.fetchone("SELECT * FROM shops WHERE id = ?", (shop_id,))
                if not target:
                    return json_resp(404, {"ok": False, "message": "Store not found."})

                # If deleting a Main Store that has child branches, promote its earliest child branch to become the new Main Store
                child_branches = db.fetchall("SELECT id FROM shops WHERE parent_shop_id = ? ORDER BY id ASC", (shop_id,))
                if child_branches:
                    new_main_id = int(child_branches[0]["id"])
                    db.execute("UPDATE shops SET parent_shop_id = NULL WHERE id = ?", (new_main_id,))
                    if len(child_branches) > 1:
                        db.execute("UPDATE shops SET parent_shop_id = ? WHERE parent_shop_id = ? AND id != ?", (new_main_id, shop_id, new_main_id))

                for child_table in (
                    "orders",
                    "payments",
                    "customers",
                    "notifications",
                    "sync_ops",
                    "support_tickets",
                    "subscription_payments",
                    "active_sessions",
                    "shop_users",
                ):
                    db.execute(f"DELETE FROM {child_table} WHERE shop_id = ?", (shop_id,))
                db.execute("DELETE FROM shops WHERE id = ?", (shop_id,))
                label = target.get("app_label") or target["name"]
                om = clean_display_phone(target.get("owner_mobile") or target["phone"])
                db.execute(
                    "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (NULL, 'platform_admin', 'admin.shop_deleted', ?, ?)",
                    (f"Deleted store '{label}' (ID #{shop_id}, Owner {om})", now),
                )
            return json_resp(200, {"ok": True})

        if method == "POST" and path == "/api/v1/admin/add-branch":
            parent_shop_id = int(body.get("parent_shop_id", 0))
            branch_label = (body.get("app_label") or "").strip()
            prefix = (body.get("prefix") or "BR2").strip().upper()[:10] or "BR2"
            if not parent_shop_id or not branch_label:
                return json_resp(422, {"ok": False, "message": "Parent shop ID and new branch App Label are required."})

            with db_session() as db:
                parent = db.fetchone("SELECT * FROM shops WHERE id = ?", (parent_shop_id,))
                if not parent:
                    return json_resp(404, {"ok": False, "message": "Parent shop not found."})
                root_main_id = int(parent.get("parent_shop_id") or parent["id"])
                owner_mob = clean_display_phone(parent.get("owner_mobile") or parent["phone"])
                owner_name = parent["owner_name"]
                plan_code = parent["plan_code"]
                new_shop = create_new_branch_shop(
                    db, owner_mob, branch_label, owner_name,
                    prefix=prefix, plan_code=plan_code, parent_shop_id=root_main_id,
                )

                # Copy all active owner logins from Main Store onto the new branch as well
                main_owners = db.fetchall(
                    "SELECT name, mobile, password_hash FROM shop_users WHERE shop_id = ? AND role = 'owner' AND is_active = 1",
                    (root_main_id,),
                )
                now = utc_now_iso()
                for mo in main_owners:
                    db.execute(
                        """INSERT INTO shop_users (shop_id, name, mobile, password_hash, role, is_active, created_at)
                           VALUES (?, ?, ?, ?, 'owner', 1, ?)
                           ON CONFLICT (shop_id, mobile) DO UPDATE SET is_active = 1, role = 'owner'""",
                        (new_shop["id"], mo["name"], mo["mobile"], mo["password_hash"], now),
                    )
                existing_owner = db.fetchone(
                    "SELECT password_hash FROM shop_users WHERE mobile = ? AND is_active = 1 ORDER BY id ASC",
                    (owner_mob,),
                ) or db.fetchone(
                    "SELECT password_hash FROM shop_users WHERE shop_id = ? AND role = 'owner' ORDER BY id ASC",
                    (root_main_id,),
                )
                pw_hash = (existing_owner or {}).get("password_hash") or hash_password("1234")
                db.execute(
                    """INSERT INTO shop_users (shop_id, name, mobile, password_hash, role, is_active, created_at)
                       VALUES (?, ?, ?, ?, 'owner', 1, ?)
                       ON CONFLICT (shop_id, mobile) DO UPDATE SET is_active = 1, role = 'owner'""",
                    (new_shop["id"], owner_name, owner_mob, pw_hash, now),
                )
                db.execute(
                    "INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'platform_admin', 'admin.branch_added', ?, ?)",
                    (new_shop["id"], f"New branch '{branch_label}' ({prefix}-) linked to owner {owner_mob}", now),
                )
            return json_resp(201, {"ok": True, "shop": serialize_shop_payload(new_shop)})

        if method == "POST" and path == "/api/v1/admin/register-shop":
            name = (body.get("name") or "").strip()
            owner_name = (body.get("owner_name") or "Shop Owner").strip()
            phone = clean_display_phone(body.get("phone") or "")
            contact_phone = (body.get("contact_phone") or phone).strip()
            address = (body.get("address") or "").strip()[:220]
            pin = (body.get("password") or "1234").strip()
            prefix = (body.get("prefix") or "JB").strip().upper()[:10] or "JB"
            plan_code = (body.get("plan_code") or "trial").strip().lower()
            if not name or not phone:
                return json_resp(422, {"ok": False, "message": "Shop name and phone are required."})

            with db_session() as db:
                shop = create_new_branch_shop(db, phone, name, owner_name, prefix=prefix, plan_code=plan_code)
                db.execute(
                    "UPDATE shops SET address = ?, contact_phone = ? WHERE id = ?",
                    (address, contact_phone, shop["id"]),
                )
                pw_hash = hash_password(pin)
                now = utc_now_iso()
                # Sync owner password across all branches belonging to this owner mobile so 1 login unlocks all their stores
                db.execute(
                    """INSERT INTO shop_users (shop_id, name, mobile, password_hash, role, is_active, created_at)
                       VALUES (?, ?, ?, ?, 'owner', 1, ?)
                       ON CONFLICT (shop_id, mobile) DO UPDATE SET password_hash = EXCLUDED.password_hash, is_active = 1""",
                    (shop["id"], owner_name, phone, pw_hash, now),
                )
                db.execute(
                    "UPDATE shop_users SET password_hash = ? WHERE mobile = ? AND role = 'owner'",
                    (pw_hash, phone),
                )
                db.execute("INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'platform_admin', 'admin.shop_provisioned', ?, ?)", (shop["id"], f"{name} ({phone})", now))
            return json_resp(201, {"ok": True})

        if method == "POST" and path == "/api/v1/admin/shop-action":
            shop_id = int(body.get("shop_id", 0))
            action = str(body.get("action") or "")
            now = utc_now_iso()
            with db_session() as db:
                s = db.fetchone("SELECT * FROM shops WHERE id = ?", (shop_id,))
                if not s:
                    return json_resp(404, {"ok": False, "message": "Shop not found"})
                if action == "suspend":
                    db.execute("UPDATE shops SET is_active = 0 WHERE id = ?", (shop_id,))
                elif action == "reactivate":
                    db.execute("UPDATE shops SET is_active = 1 WHERE id = ?", (shop_id,))
                elif action == "expire_readonly":
                    past = (utc_now() - timedelta(days=10)).strftime("%Y-%m-%d")
                    db.execute("UPDATE shops SET subscription_status = 'expired_readonly', expires_at = ?, grace_ends_at = ? WHERE id = ?", (past, past, shop_id))
                elif action == "activate_trial":
                    trial_exp = (utc_now() + timedelta(days=FREE_TRIAL_DAYS)).strftime("%Y-%m-%d")
                    trial_grace = (utc_now() + timedelta(days=FREE_TRIAL_DAYS + GRACE_PERIOD_DAYS)).strftime("%Y-%m-%d")
                    db.execute(
                        "UPDATE shops SET plan_code = 'trial', billing_cycle = 'trial', subscription_status = 'trialing', expires_at = ?, grace_ends_at = ?, is_active = 1 WHERE id = ?",
                        (trial_exp, trial_grace, shop_id),
                    )
                elif action in ("renew_monthly", "renew_annual"):
                    cycle = "annual" if action == "renew_annual" else "monthly"
                    days = 365 if cycle == "annual" else 30
                    new_exp = (utc_now() + timedelta(days=days)).strftime("%Y-%m-%d")
                    new_grace = (utc_now() + timedelta(days=days + GRACE_PERIOD_DAYS)).strftime("%Y-%m-%d")
                    paid_plan_code = "starter" if s["plan_code"] == "trial" else s["plan_code"]
                    plan = db.fetchone("SELECT * FROM plans WHERE code = ?", (paid_plan_code,)) or {"monthly_php": 699.0, "annual_php": 6990.0}
                    amt = float(plan["annual_php"] if cycle == "annual" else plan["monthly_php"])
                    db.execute(
                        "UPDATE shops SET plan_code = ?, subscription_status = 'active', billing_cycle = ?, expires_at = ?, grace_ends_at = ?, currency = 'PHP', decimals = 2, is_active = 1 WHERE id = ?",
                        (paid_plan_code, cycle, new_exp, new_grace, shop_id),
                    )
                    db.execute(
                        "INSERT INTO subscription_payments (shop_id, plan_code, billing_cycle, currency, amount, reference, paid_at) VALUES (?, ?, ?, 'PHP', ?, ?, ?)",
                        (shop_id, paid_plan_code, cycle, amt, f"SUB-{int(time.time())}", now),
                    )
                db.execute("INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'platform_admin', ?, ?, ?)", (shop_id, f"shop.{action}", s["name"], now))
            return json_resp(200, {"ok": True})

        if method == "POST" and path == "/api/v1/admin/toggle-ticket-consent":
            tid = int(body.get("ticket_id", 0))
            with db_session() as db:
                t = db.fetchone("SELECT * FROM support_tickets WHERE id = ?", (tid,))
                if t:
                    nv = 0 if t["owner_consent_granted"] else 1
                    db.execute("UPDATE support_tickets SET owner_consent_granted = ? WHERE id = ?", (nv, tid))
                    db.execute("INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'shop_owner', 'support.consent_toggled', ?, ?)", (t["shop_id"], f"Ticket #{tid} consent={nv}", utc_now_iso()))
            return json_resp(200, {"ok": True})

        if method == "GET" and path.startswith("/api/v1/admin/tickets/") and path.endswith("/inspect"):
            tid = int(path.split("/")[5])
            with db_session() as db:
                t = db.fetchone("SELECT * FROM support_tickets WHERE id = ?", (tid,))
                if not t or not t["owner_consent_granted"]:
                    db.execute("INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'platform_admin', 'admin.unauthorized_inspection_blocked', ?, ?)", (t["shop_id"] if t else None, f"Ticket #{tid}", utc_now_iso()))
                    return json_resp(403, {"ok": False, "message": "Privacy Guard: Shop owner has not granted transaction inspection consent for this ticket."})
                db.execute("INSERT INTO audit_logs (shop_id, actor, action, details, created_at) VALUES (?, 'platform_admin', 'admin.authorized_support_inspection', ?, ?)", (t["shop_id"], f"Ticket #{tid}", utc_now_iso()))
                orders = db.fetchall("SELECT order_number, invoice_number, customer_name, total_amount, balance_due, payment_status, stage, ordered_at FROM orders WHERE shop_id = ? ORDER BY ordered_at DESC LIMIT 25", (t["shop_id"],))
            return json_resp(200, {"ok": True, "orders": orders})

        if method == "POST" and path == "/api/v1/admin/simulate-webhook-delivered":
            nid = str(body.get("notification_id") or "")
            with db_session() as db:
                db.execute("UPDATE notifications SET status = 'delivered' WHERE id = ?", (nid,))
            return json_resp(200, {"ok": True})

    return json_resp(404, {"ok": False, "message": f"Route {path} not found"})


ADMIN_PORTAL_HTML = """<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>JB Technologies LLC — LaundryExpress POS SaaS Admin Console</title>
<style>
  * { box-sizing: border-box; }
  body { margin: 0; font-family: system-ui, -apple-system, Segoe UI, Roboto, sans-serif; background: #F1F5F9; color: #0F172A; min-height: 100vh; }
  .shell { display: flex; min-height: 100vh; }
  aside { width: 255px; background: #0F172A; color: #fff; padding: 20px; display: flex; flex-direction: column; justify-content: space-between; flex-shrink: 0; }
  main { flex: 1; padding: 26px; overflow-y: auto; }
  .nav-item { display: block; width: 100%; text-align: left; background: none; border: none; color: #CBD5E1; padding: 11px 14px; border-radius: 10px; font-weight: 600; font-size: 14px; cursor: pointer; margin-bottom: 4px; }
  .nav-item.active, .nav-item:hover { background: #0284C7; color: #fff; }
  .kpis { display: grid; grid-template-columns: repeat(auto-fit, minmax(175px, 1fr)); gap: 14px; margin-bottom: 22px; }
  .card { background: #fff; border: 1px solid #E2E8F0; border-radius: 14px; padding: 18px; margin-bottom: 18px; }
  .kpi-lbl { font-size: 11px; font-weight: 700; text-transform: uppercase; color: #64748B; }
  .kpi-num { font-size: 26px; font-weight: 800; margin-top: 6px; }
  table { width: 100%; border-collapse: collapse; font-size: 13px; }
  th { text-align: left; padding: 10px 8px; border-bottom: 2px solid #E2E8F0; color: #64748B; font-size: 12px; }
  td { padding: 11px 8px; border-bottom: 1px solid #F1F5F9; }
  .badge { padding: 3px 9px; border-radius: 999px; font-size: 11px; font-weight: 700; }
  .bg-green { background: #DCFCE7; color: #166534; }
  .bg-amber { background: #FEF3C7; color: #92400E; }
  .bg-rose { background: #FFE4E6; color: #9F1239; }
  .bg-blue { background: #E0F2FE; color: #075985; }
  .btn { padding: 7px 12px; border-radius: 8px; border: 1px solid #CBD5E1; background: #fff; font-weight: 700; font-size: 12px; cursor: pointer; margin-right: 4px; }
  .btn-primary { background: #0284C7; color: #fff; border-color: #0284C7; }
  .btn-green { background: #16A34A; color: #fff; border-color: #16A34A; }
  .btn-rose { background: #FFF1F2; color: #BE123C; border-color: #FECDD3; }
  input, select { padding: 9px 12px; border: 1px solid #CBD5E1; border-radius: 8px; font-size: 13px; }
  .login-wrap { min-height: 100vh; background: #0F172A; display: flex; align-items: center; justify-content: center; padding: 16px; }
  .login-box { background: #fff; border-radius: 18px; max-width: 410px; width: 100%; padding: 28px; box-shadow: 0 20px 40px rgba(0,0,0,0.3); }
  .row-main-store td { background: #FFFFFF; }
  .row-branch-store td { background: #F8FAFC; }
  .row-branch-store td:first-child { padding-left: 28px; border-left: 4px solid #0284C7; }
  .adm-modal-bg { position: fixed; inset: 0; background: rgba(15,23,42,0.58); display: flex; align-items: center; justify-content: center; z-index: 200; padding: 16px; }
  .adm-modal { background: #fff; border-radius: 16px; max-width: 540px; width: 100%; padding: 22px; box-shadow: 0 20px 50px rgba(0,0,0,0.28); max-height: 92vh; overflow-y: auto; }
  .adm-grid2 { display: grid; grid-template-columns: 1fr 1fr; gap: 12px; margin-bottom: 12px; }
  .adm-lbl { display: block; font-size: 11px; font-weight: 700; color: #475569; margin-bottom: 4px; text-transform: uppercase; }
</style>
</head>
<body>
<div id="root"></div>

<script>
const TOKEN_KEY = 'jb_admin_bearer_token';
let adminToken = localStorage.getItem(TOKEN_KEY) || '';
let currentTab = 'overview';
let lastData = null;
let inspectedOrders = null;
let editingShopId = null;
let deletingShopId = null;
let deleteErrorMsg = '';

function authHeaders() {
  return { 'Content-Type': 'application/json', 'Authorization': 'Bearer ' + adminToken };
}

async function doAdminLogin(ev) {
  ev.preventDefault();
  const email = document.getElementById('adm-email').value;
  const password = document.getElementById('adm-pass').value;
  const res = await fetch('/api/v1/admin/login', {
    method: 'POST', headers: {'Content-Type': 'application/json'},
    body: JSON.stringify({ email, password })
  });
  const data = await res.json();
  if (!res.ok) {
    document.getElementById('adm-err').textContent = data.message || 'Sign in failed';
    return;
  }
  adminToken = data.token;
  localStorage.setItem(TOKEN_KEY, adminToken);
  renderRoot();
  fetchOverview();
}

function adminLogout() {
  adminToken = '';
  localStorage.removeItem(TOKEN_KEY);
  lastData = null;
  renderRoot();
}

function setTab(t) {
  currentTab = t;
  renderRoot();
}

async function fetchOverview(forceRender) {
  if (!adminToken) { renderRoot(); return; }
  try {
    const res = await fetch('/api/v1/admin/overview', { headers: authHeaders() });
    if (res.status === 401) { adminLogout(); return; }
    lastData = await res.json();
    const activeTag = document.activeElement ? document.activeElement.tagName : '';
    const modalOpen = !!(editingShopId || deletingShopId);
    if (forceRender || (!modalOpen && activeTag !== 'INPUT' && activeTag !== 'SELECT' && activeTag !== 'TEXTAREA')) {
      renderRoot();
    }
  } catch (e) {}
}

async function saveAppRelease(syncBundledOnly) {
  let payload;
  if (syncBundledOnly) {
    payload = { sync_bundled: true, force_update: !!(document.getElementById('ota-force') && document.getElementById('ota-force').checked) };
  } else {
    payload = {
      version_code: Number(document.getElementById('ota-code').value) || 2,
      version_name: document.getElementById('ota-name').value,
      release_notes: document.getElementById('ota-notes').value,
      force_update: document.getElementById('ota-force').checked
    };
  }
  try {
    const res = await fetch('/api/v1/admin/app-release', {
      method: 'POST', headers: authHeaders(), body: JSON.stringify(payload)
    });
    if (res.status === 401) {
      alert('Your Admin session expired after a cloud server restart. Please sign in again to broadcast the update.');
      adminLogout();
      return;
    }
    const data = await res.json();
    if (res.ok && data.ok) {
      const rel = data.app_release || payload;
      alert('🚀 App Update Broadcast SENT (v' + rel.version_name + ', Build #' + rel.version_code + ')! All connected shop phones with older builds will pop up the Update Prompt within 5–12 seconds.');
      fetchOverview(true);
    } else {
      alert('Could not broadcast update: ' + (data.message || ('HTTP ' + res.status)));
    }
  } catch (err) {
    alert('Network error while broadcasting update — please try again.');
  }
}

async function savePlan(code) {
  const payload = {
    code: code,
    name: document.getElementById('pl-name-' + code).value,
    monthly_php: Number(document.getElementById('pl-mo-' + code).value) || 0,
    annual_php: Number(document.getElementById('pl-yr-' + code).value) || 0,
    max_employees: Number(document.getElementById('pl-emp-' + code).value) || 1,
    whatsapp_quota: Number(document.getElementById('pl-wa-' + code).value) || 0,
    sms_quota: Number(document.getElementById('pl-sms-' + code).value) || 0
  };
  const res = await fetch('/api/v1/admin/update-plan', {
    method: 'POST', headers: authHeaders(), body: JSON.stringify(payload)
  });
  if (res.ok) {
    alert('Saved ' + payload.name + ': ₱' + payload.monthly_php.toFixed(2) + '/mo · ₱' + payload.annual_php.toFixed(2) + '/yr');
    fetchOverview(true);
  }
}

async function shopAction(shopId, action) {
  await fetch('/api/v1/admin/shop-action', {
    method: 'POST', headers: authHeaders(),
    body: JSON.stringify({ shop_id: shopId, action: action })
  });
  fetchOverview(true);
}

async function saveShopBranding(shopId) {
  const app_label = document.getElementById('sb-lbl-' + shopId).value.trim();
  const owner_name = document.getElementById('sb-own-' + shopId).value.trim();
  const prefix = document.getElementById('sb-pfx-' + shopId).value.trim();
  const owner_mobile = document.getElementById('sb-mob-' + shopId).value.trim();
  if (!app_label) { alert('App Label cannot be empty.'); return; }
  const res = await fetch('/api/v1/admin/update-shop-branding', {
    method: 'POST', headers: authHeaders(),
    body: JSON.stringify({ shop_id: shopId, app_label, owner_name, prefix, owner_mobile })
  });
  if (res.ok) {
    alert('Saved "' + app_label + '" (' + (prefix || 'JB').toUpperCase() + '-) linked to Owner Mobile ' + owner_mobile + '! All stores sharing this Owner Mobile appear under one Owner login.');
    fetchOverview(true);
  }
}

async function addOwnerBranch(parentShopId, ownerName, ownerMob) {
  const app_label = prompt('Enter Personalized App Label for ' + ownerName + ' (' + ownerMob + ') new store branch:', '');
  if (!app_label || !app_label.trim()) return;
  const prefix = prompt('Enter Receipt / Order Prefix for "' + app_label.trim() + '" (e.g. BR2, MK, QC):', 'BR2') || 'BR2';
  const res = await fetch('/api/v1/admin/add-branch', {
    method: 'POST', headers: authHeaders(),
    body: JSON.stringify({ parent_shop_id: parentShopId, app_label: app_label.trim(), prefix: prefix.trim() })
  });
  if (res.ok) {
    alert('New store branch "' + app_label.trim() + '" created directly under its Main Store and linked to ' + ownerMob + '!');
    fetchOverview(true);
  } else {
    const d = await res.json();
    alert(d.message || 'Could not add branch.');
  }
}

function openEditShopModal(shopId) {
  editingShopId = shopId;
  renderRoot();
}

function closeEditShopModal() {
  editingShopId = null;
  renderRoot();
}

async function submitEditShopModal(ev) {
  ev.preventDefault();
  if (!editingShopId) return;
  const payload = {
    shop_id: editingShopId,
    app_label: document.getElementById('ed-label').value.trim(),
    prefix: document.getElementById('ed-prefix').value.trim(),
    owner_name: document.getElementById('ed-owner').value.trim(),
    owner_mobile: document.getElementById('ed-mobile').value.trim(),
    contact_phone: document.getElementById('ed-cphone').value.trim(),
    address: document.getElementById('ed-address').value.trim(),
    new_password: document.getElementById('ed-pass').value.trim(),
    plan_code: document.getElementById('ed-plan').value,
    subscription_status: document.getElementById('ed-status').value,
    expires_at: document.getElementById('ed-expires').value,
    is_active: document.getElementById('ed-active').value === '1' ? 1 : 0,
    parent_shop_id: Number(document.getElementById('ed-parent').value) || 0
  };
  const res = await fetch('/api/v1/admin/update-shop', {
    method: 'POST', headers: authHeaders(),
    body: JSON.stringify(payload)
  });
  const data = await res.json();
  if (!res.ok) {
    alert(data.message || 'Failed to update store.');
    return;
  }
  editingShopId = null;
  await fetchOverview(true);
}

function openDeleteShopModal(shopId) {
  deletingShopId = shopId;
  deleteErrorMsg = '';
  renderRoot();
  setTimeout(() => {
    const inp = document.getElementById('del-adm-pass');
    if (inp) inp.focus();
  }, 40);
}

function closeDeleteShopModal() {
  deletingShopId = null;
  deleteErrorMsg = '';
  renderRoot();
}

async function submitDeleteShopModal(ev) {
  ev.preventDefault();
  if (!deletingShopId) return;
  const pw = document.getElementById('del-adm-pass').value;
  if (!pw) {
    deleteErrorMsg = 'Please enter your Administrator password to confirm deletion.';
    renderRoot();
    return;
  }
  const res = await fetch('/api/v1/admin/delete-shop', {
    method: 'POST', headers: authHeaders(),
    body: JSON.stringify({ shop_id: deletingShopId, admin_password: pw })
  });
  const data = await res.json();
  if (!res.ok) {
    deleteErrorMsg = data.message || 'Incorrect Administrator password.';
    renderRoot();
    return;
  }
  deletingShopId = null;
  deleteErrorMsg = '';
  await fetchOverview(true);
}

async function registerShop(ev) {
  ev.preventDefault();
  const payload = {
    name: document.getElementById('ns-name').value,
    owner_name: document.getElementById('ns-owner').value,
    phone: document.getElementById('ns-phone').value,
    contact_phone: document.getElementById('ns-cphone').value || document.getElementById('ns-phone').value,
    address: document.getElementById('ns-address').value || '',
    password: document.getElementById('ns-pin').value,
    prefix: document.getElementById('ns-prefix').value || 'JB',
    currency: 'PHP',
    plan_code: document.getElementById('ns-plan').value
  };
  const res = await fetch('/api/v1/admin/register-shop', {
    method: 'POST', headers: authHeaders(), body: JSON.stringify(payload)
  });
  if (res.ok) {
    alert('Shop onboarded! Give the shop owner Mobile: ' + payload.phone + ' and PIN/Password: ' + payload.password);
    fetchOverview(true);
  }
}

async function simulateDelivered(id) {
  await fetch('/api/v1/admin/simulate-webhook-delivered', {
    method: 'POST', headers: authHeaders(), body: JSON.stringify({ notification_id: id })
  });
  fetchOverview();
}

async function toggleConsent(tid) {
  inspectedOrders = null;
  await fetch('/api/v1/admin/toggle-ticket-consent', {
    method: 'POST', headers: authHeaders(), body: JSON.stringify({ ticket_id: tid })
  });
  fetchOverview();
}

async function inspectTicket(tid) {
  const res = await fetch('/api/v1/admin/tickets/' + tid + '/inspect', { headers: authHeaders() });
  const data = await res.json();
  if (!res.ok) { alert(data.message); fetchOverview(); return; }
  inspectedOrders = data.orders;
  fetchOverview();
}

function renderRoot() {
  const root = document.getElementById('root');
  if (!adminToken) {
    root.innerHTML = `
      <div class="login-wrap">
        <form class="login-box" onsubmit="doAdminLogin(event)">
          <div style="font-size:11px;font-weight:800;color:#0284C7;letter-spacing:1px">JB TECHNOLOGIES LLC</div>
          <h2 style="margin:6px 0 4px">LaundryExpress POS Admin</h2>
          <p style="margin:0 0 18px;font-size:13px;color:#64748B">Sign in to manage laundry shops & subscriptions.</p>
          <div id="adm-err" style="color:#BE123C;font-size:13px;font-weight:600;margin-bottom:10px"></div>
          <div style="margin-bottom:12px">
            <label style="display:block;font-size:12px;font-weight:700;margin-bottom:4px">Admin Email</label>
            <input id="adm-email" type="email" value="admin@jbtechnologies.com" style="width:100%" required>
          </div>
          <div style="margin-bottom:18px">
            <label style="display:block;font-size:12px;font-weight:700;margin-bottom:4px">Admin Password</label>
            <input id="adm-pass" type="password" placeholder="Enter ADMIN_PASSWORD" style="width:100%" required>
          </div>
          <button class="btn btn-primary" type="submit" style="width:100%;padding:12px;font-size:14px">Sign In to Console</button>
        </form>
      </div>
    `;
    return;
  }

  const d = lastData;
  let content = '<p>Loading cloud database...</p>';
  if (d) {
    const totalOrders = d.shops.reduce((s, x) => s + x.orders_count, 0);
    const activeShops = d.shops.filter(x => x.is_active).length;

    if (currentTab === 'overview') {
      content = `
        <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:18px">
          <div>
            <h1 style="margin:0 0 4px">Platform Overview & SaaS Subscriptions</h1>
            <div style="font-size:13px;color:#64748B">Database Engine: <b>${d.db_engine}</b></div>
          </div>
        </div>
        <div class="kpis">
          <div class="card"><div class="kpi-lbl">Registered Shops</div><div class="kpi-num">${d.shops.length}</div></div>
          <div class="card"><div class="kpi-lbl">Active Shops</div><div class="kpi-num" style="color:#16A34A">${activeShops}</div></div>
          <div class="card"><div class="kpi-lbl">Cloud-Synced Orders</div><div class="kpi-num" style="color:#0284C7">${totalOrders}</div></div>
          <div class="card"><div class="kpi-lbl">WhatsApp / SMS Logs</div><div class="kpi-num" style="color:#7C3AED">${d.notifications.length}</div></div>
        </div>
        <div class="card" style="border:1.5px solid #BAE6FD;background:#F0F9FF;display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:10px">
          <div>
            <div style="font-size:11px;font-weight:800;color:#0369A1;letter-spacing:0.6px">🚀 LIVE OTA APP UPDATE BROADCASTER</div>
            <div style="font-size:14px;font-weight:800;margin-top:2px">Broadcasting: <span style="color:#0284C7">v${(d.app_release && d.app_release.version_name) || '1.0.2'} (Build #${(d.app_release && d.app_release.version_code) || 2})</span> · Bundled APK: <b>v${(d.app_release && d.app_release.bundled_version_name) || (d.app_release && d.app_release.version_name) || 'latest'} (#${(d.app_release && d.app_release.bundled_version_code) || (d.app_release && d.app_release.version_code) || 2})</b></div>
            <div style="font-size:12px;color:#475569;margin-top:2px">Last Broadcast: ${(d.app_release && d.app_release.updated_at) || 'Auto'} · Re-pushing pops up the Update Prompt even on phones that tapped "Remind Me Later".</div>
          </div>
          <div style="display:flex;gap:8px;flex-wrap:wrap">
            <button class="btn btn-primary" onclick="saveAppRelease(true)">📢 Re-Broadcast Latest APK Update Now</button>
            <button class="btn" style="background:#fff" onclick="setTab('shops')">⚙️ Edit Notes / Force Update</button>
          </div>
        </div>
        <div class="card">
          <h3 style="margin-top:0">Subscription Revenue (PhP ₱)</h3>
          <table>
            <thead><tr><th>Currency</th><th>Subscription Payments</th><th>Total Revenue</th></tr></thead>
            <tbody>${d.revenue.map(r => `<tr><td><b>PhP (₱)</b></td><td>${r.payments_count}</td><td><b>₱${Number(r.total_revenue).toFixed(2)}</b></td></tr>`).join('')}</tbody>
          </table>
        </div>
        <div class="card">
          <h3 style="margin-top:0">Subscribed Laundry Businesses (Main Stores & Nested Branches)</h3>
          <p style="margin:0 0 12px;font-size:12px;color:#64748B"><b>Store Hierarchy & Editing:</b> Branch stores appear nested directly underneath their <b>Main Store</b>. Use <b>✏️ Edit</b> to modify any store details, <b>＋ Add Branch</b> to add a branch under a Main Store, or <b>🗑️ Delete</b> (requires Admin Password) to permanently remove a store.</p>
          <table>
            <thead><tr><th>Store Hierarchy, App Label & Owner</th><th>Order Prefix</th><th>Owner Login Mobile</th><th>Plan & Status</th><th>Expires</th><th>Orders & Sales</th><th>Store & Subscription Actions</th></tr></thead>
            <tbody>
              ${d.shops.map(s => `
                <tr class="${s.is_branch ? 'row-branch-store' : 'row-main-store'}">
                  <td>
                    <div style="margin-bottom:5px;display:flex;align-items:center;gap:6px;flex-wrap:wrap">
                      ${s.is_branch
                        ? `<span class="badge bg-blue">↳ BRANCH #${s.branch_index} OF ${(s.parent_shop_name || 'Main Store').replace(/</g, '&lt;')}</span>`
                        : `<span class="badge" style="background:#0F172A;color:#fff">🏢 MAIN STORE</span>`
                      }
                      ${(!s.is_branch && s.branch_count > 0)
                        ? `<span class="badge bg-blue">▾ ${s.branch_count} ${s.branch_count === 1 ? 'Branch' : 'Branches'} · Chain: ₱${Number(s.chain_sales || 0).toFixed(2)}</span>`
                        : ''
                      }
                    </div>
                    <input id="sb-lbl-${s.id}" value="${(s.app_label || s.name || '').replace(/"/g, '&quot;')}" style="width:190px;font-weight:700;margin-bottom:4px" title="Personalized App Label shown on Shop Phone"><br>
                    <input id="sb-own-${s.id}" value="${(s.owner_name || '').replace(/"/g, '&quot;')}" style="width:190px;font-size:11px;padding:5px 8px" placeholder="Owner Name">
                  </td>
                  <td>
                    <input id="sb-pfx-${s.id}" value="${(s.prefix || 'JB').replace(/"/g, '&quot;')}" style="width:64px;font-weight:700;text-transform:uppercase"><br>
                    <button class="btn btn-primary" style="margin-top:4px" onclick="saveShopBranding(${s.id})">💾 Save</button>
                  </td>
                  <td>
                    <input id="sb-mob-${s.id}" value="${(s.owner_mobile || s.display_phone || s.phone || '').replace(/"/g, '&quot;')}" style="width:132px;font-size:12px;padding:5px 8px;margin-bottom:4px" title="Owner Login Mobile"><br>
                    ${!s.is_branch
                      ? `<button class="btn" style="padding:3px 8px;font-size:11px;margin-top:2px" onclick="addOwnerBranch(${s.id}, '${(s.owner_name || 'Owner').replace(/'/g, '')}', '${(s.owner_mobile || s.display_phone || s.phone || '').replace(/'/g, '')}')">＋ Add Branch</button>`
                      : `<span style="font-size:11px;color:#64748B">Linked to Main Owner</span>`
                    }
                  </td>
                  <td>
                    <span class="badge ${s.subscription_status==='active'?'bg-green':(s.subscription_status==='expired_readonly'?'bg-amber':'bg-blue')}">${s.plan_code.toUpperCase()} · ${s.subscription_status.toUpperCase()}</span>
                    ${!s.is_active ? '<span class="badge bg-rose">SUSPENDED</span>' : ''}
                    <div style="font-size:11px;color:#475569;margin-top:5px;font-weight:600">👥 Staff: <b>${s.active_staff_count || 0}/${s.max_staff || 2}</b> · Logins: <b>${s.active_logins_count || 0}/${1 + (s.max_staff || 2)}</b></div>
                  </td>
                  <td>${s.expires_at}</td>
                  <td><b>${s.orders_count}</b> (₱${Number(s.aggregate_sales).toFixed(2)})</td>
                  <td>
                    <div style="display:flex;flex-wrap:wrap;gap:4px;margin-bottom:5px">
                      <button class="btn btn-primary" onclick="openEditShopModal(${s.id})">✏️ Edit</button>
                      <button class="btn btn-rose" onclick="openDeleteShopModal(${s.id})">🗑️ Delete</button>
                    </div>
                    <div style="display:flex;flex-wrap:wrap;gap:4px">
                      <button class="btn" style="background:#E0F2FE;color:#0369A1;border-color:#BAE6FD" onclick="shopAction(${s.id}, 'activate_trial')" title="Set 14-Day Testing Trial">🧪 14d Trial</button>
                      <button class="btn btn-green" onclick="shopAction(${s.id}, 'renew_monthly')">+1 Mo</button>
                      <button class="btn btn-green" onclick="shopAction(${s.id}, 'renew_annual')">+1 Yr</button>
                      <button class="btn" onclick="shopAction(${s.id}, 'expire_readonly')">Expire</button>
                      <button class="btn" onclick="shopAction(${s.id}, '${s.is_active ? 'suspend' : 'reactivate'}')">${s.is_active ? 'Suspend' : 'Reactivate'}</button>
                    </div>
                  </td>
                </tr>
              `).join('')}
            </tbody>
          </table>
        </div>
      `;
    } else if (currentTab === 'shops') {
      content = `
        <h1 style="margin:0 0 16px">Onboard New Customer Shop & Edit Subscription Costs (PhP ₱)</h1>
        <div class="card">
          <h3 style="margin-top:0">Register & Activate New Laundry Business (PhP ₱)</h3>
          <form onsubmit="registerShop(event)" style="display:grid;grid-template-columns:repeat(auto-fit,minmax(165px,1fr));gap:10px">
            <input id="ns-name" placeholder="Personalized App Label (e.g. Suds & Fold)" required>
            <input id="ns-prefix" placeholder="Receipt Prefix (e.g. SF)" value="JB" maxlength="8" required>
            <input id="ns-owner" placeholder="Owner Full Name" required>
            <input id="ns-phone" placeholder="Owner Login Mobile (e.g. 0917...)" required>
            <input id="ns-cphone" placeholder="Shop Contact No. for Receipt (e.g. 0917...)">
            <input id="ns-address" placeholder="Shop Address for Receipt (e.g. 123 Rizal Ave.)">
            <input id="ns-pin" placeholder="Initial Password / PIN" value="1234" required>
            <select id="ns-plan">${d.plans.map(p => `<option value="${p.code}">${p.code === 'trial' ? `${p.name} — Free 14 Days` : `${p.name} (₱${p.monthly_php.toFixed(2)}/mo)`}</option>`).join('')}</select>
            <button class="btn btn-primary" type="submit" style="padding:10px">＋ Create Shop Account</button>
          </form>
        </div>
        <div class="card">
          <h3 style="margin-top:0">Edit Subscription Package Pricing & Limits (PhP ₱)</h3>
          <p style="margin:0 0 14px;font-size:12px;color:#64748B">Changes saved here update your Neon PostgreSQL database immediately and sync automatically to all Android phones.</p>
          <table>
            <thead><tr><th>Package Name</th><th>Monthly Cost (PhP ₱)</th><th>Annual Cost (PhP ₱)</th><th>Max Staff</th><th>WhatsApp / Mo</th><th>SMS / Mo</th><th>Action</th></tr></thead>
            <tbody>
              ${d.plans.map(p => `
                <tr>
                  <td><input id="pl-name-${p.code}" value="${p.name}" style="width:145px;font-weight:700"></td>
                  <td>₱ <input id="pl-mo-${p.code}" type="number" step="0.01" value="${p.monthly_php}" style="width:95px"></td>
                  <td>₱ <input id="pl-yr-${p.code}" type="number" step="0.01" value="${p.annual_php}" style="width:105px"></td>
                  <td><input id="pl-emp-${p.code}" type="number" value="${p.max_employees}" style="width:65px"></td>
                  <td><input id="pl-wa-${p.code}" type="number" value="${p.whatsapp_quota}" style="width:75px"></td>
                  <td><input id="pl-sms-${p.code}" type="number" value="${p.sms_quota}" style="width:75px"></td>
                  <td><button class="btn btn-green" onclick="savePlan('${p.code}')">💾 Save Price</button></td>
                </tr>
              `).join('')}
            </tbody>
          </table>
        </div>
        <div class="card">
          <h3 style="margin-top:0">🚀 App Auto-Update Broadcast (OTA Prompt for Shop Owners)</h3>
          <p style="margin:0 0 12px;font-size:12px;color:#64748B">Whenever a shop owner's installed APK build number is lower than <b>Latest Build #</b> below, an Update Prompt pops up automatically on their phone as soon as they connect to the internet.</p>
          <div style="display:grid;grid-template-columns:130px 150px 1fr;gap:10px;margin-bottom:10px">
            <div><label style="font-size:11px;font-weight:700">Latest Build #</label><input id="ota-code" type="number" value="${(d.app_release && d.app_release.version_code) || 2}" style="width:100%"></div>
            <div><label style="font-size:11px;font-weight:700">Version Name</label><input id="ota-name" value="${(d.app_release && d.app_release.version_name) || '1.0.2'}" style="width:100%"></div>
            <div><label style="font-size:11px;font-weight:700">What's New (Shown on Shop Owner's Popup)</label><input id="ota-notes" value="${((d.app_release && d.app_release.release_notes) || '').replace(/"/g, '&quot;')}" style="width:100%"></div>
          </div>
          <div style="display:flex;align-items:center;justify-content:space-between;flex-wrap:wrap;gap:10px">
            <label style="display:flex;align-items:center;gap:8px;font-size:12px;font-weight:700;cursor:pointer">
              <input id="ota-force" type="checkbox" ${d.app_release && d.app_release.force_update ? 'checked' : ''}>
              Mandatory Update (Hide "Remind Me Later" button on shop phones)
            </label>
            <div style="display:flex;gap:8px;flex-wrap:wrap">
              <button class="btn" onclick="saveAppRelease(true)">🔄 Sync & Broadcast Bundled APK (v${(d.app_release && d.app_release.bundled_version_name) || 'latest'})</button>
              <button class="btn btn-primary" onclick="saveAppRelease(false)">📢 Save & Broadcast Update Prompt</button>
            </div>
          </div>
        </div>
      `;
    } else if (currentTab === 'messaging') {
      content = `
        <h1 style="margin:0 0 8px">WhatsApp Cloud API & Delivery Webhooks</h1>
        <p style="margin:0 0 18px;color:#64748B;font-size:13px">Webhook URL for Meta App Dashboard: <code>${location.origin}/api/v1/webhooks/whatsapp</code></p>
        <div class="card">
          <table>
            <thead><tr><th>Time</th><th>Shop</th><th>Channel</th><th>Order</th><th>Event</th><th>Recipient</th><th>Status</th><th>Action</th></tr></thead>
            <tbody>
              ${d.notifications.length === 0 ? '<tr><td colspan="8">No SMS or WhatsApp notifications dispatched yet.</td></tr>' :
                d.notifications.map(n => `
                  <tr>
                    <td>${n.created_at.slice(11,19)}</td>
                    <td>${n.shop_name}</td>
                    <td><span class="badge bg-blue">${(n.channel || 'sms').toUpperCase()}</span></td>
                    <td><b>${n.order_number}</b></td>
                    <td>${n.event_type}</td>
                    <td>${n.mobile}</td>
                    <td><span class="badge ${n.status==='delivered'?'bg-green':'bg-blue'}">${n.status.toUpperCase()}</span></td>
                    <td>${n.status === 'submitted' ? `<button class="btn btn-green" onclick="simulateDelivered('${n.id}')">✓ Mark Delivered</button>` : 'Confirmed'}</td>
                  </tr>
                `).join('')}
            </tbody>
          </table>
        </div>
      `;
    } else if (currentTab === 'support') {
      content = `
        <h1 style="margin:0 0 8px">Privacy-Guarded Support & Audit Trail</h1>
        <div class="card">
          <h3 style="margin-top:0">Support Requests</h3>
          <table>
            <thead><tr><th>ID</th><th>Shop</th><th>Subject</th><th>Owner Consent</th><th>Action</th></tr></thead>
            <tbody>
              ${d.tickets.map(t => `
                <tr>
                  <td>#${t.id}</td>
                  <td><b>${t.shop_name}</b></td>
                  <td>[${t.category.toUpperCase()}] ${t.subject}</td>
                  <td><span class="badge ${t.owner_consent_granted ? 'bg-green' : 'bg-rose'}">${t.owner_consent_granted ? 'GRANTED' : 'LOCKED'}</span></td>
                  <td>
                    <button class="btn" onclick="toggleConsent(${t.id})">Toggle Consent</button>
                    <button class="btn btn-primary" onclick="inspectTicket(${t.id})">Inspect Orders</button>
                  </td>
                </tr>
              `).join('')}
            </tbody>
          </table>
        </div>
        ${inspectedOrders ? `
          <div class="card" style="border:2px solid #F59E0B;background:#FFFBEB">
            <h3 style="margin-top:0">Audited Support Inspection (${inspectedOrders.length} orders)</h3>
            <table>
              <thead><tr><th>Order No</th><th>Invoice</th><th>Customer</th><th>Stage</th><th>Total</th><th>Balance</th><th>Status</th></tr></thead>
              <tbody>${inspectedOrders.map(o => `<tr><td><b>${o.order_number}</b></td><td>${o.invoice_number}</td><td>${o.customer_name}</td><td>${o.stage.toUpperCase()}</td><td>${o.total_amount}</td><td>${o.balance_due}</td><td>${o.payment_status.toUpperCase()}</td></tr>`).join('')}</tbody>
            </table>
          </div>
        ` : ''}
        <div class="card">
          <h3 style="margin-top:0">Security Audit Trail</h3>
          <table>
            <thead><tr><th>Timestamp</th><th>Actor</th><th>Action</th><th>Details</th></tr></thead>
            <tbody>${d.audit_logs.map(a => `<tr><td>${a.created_at}</td><td>${a.actor}</td><td><b>${a.action}</b></td><td>${a.details || ''}</td></tr>`).join('')}</tbody>
          </table>
        </div>
      `;
    }
  }

  root.innerHTML = `
    <div class="shell">
      <aside>
        <div>
          <div style="font-size:11px;font-weight:800;color:#38BDF8;letter-spacing:1px">JB TECHNOLOGIES LLC</div>
          <div style="font-size:20px;font-weight:800;margin-top:4px">LaundryExpress POS</div>
          <div style="font-size:12px;color:#94A3B8;margin-bottom:22px">Cloud Administration</div>
          <button class="nav-item ${currentTab==='overview'?'active':''}" onclick="setTab('overview')">Overview & Subscriptions</button>
          <button class="nav-item ${currentTab==='shops'?'active':''}" onclick="setTab('shops')">Onboard Shops & Plans</button>
          <button class="nav-item ${currentTab==='messaging'?'active':''}" onclick="setTab('messaging')">WhatsApp & Webhooks</button>
          <button class="nav-item ${currentTab==='support'?'active':''}" onclick="setTab('support')">Privacy Support & Audit</button>
          <hr style="border:none;border-top:1px solid #1E293B;margin:16px 0">
          <a href="/download-apk" style="display:block;color:#4ADE80;text-decoration:none;font-size:13px;font-weight:700;padding:6px 0">⬇ Download Android APK</a>
          <a href="/ios" target="_blank" style="display:block;color:#38BDF8;text-decoration:none;font-size:13px;font-weight:700;padding:6px 0">🍎 Open Dedicated iOS App (/ios)</a>
        </div>
        <div>
          <button class="btn btn-rose" style="width:100%" onclick="adminLogout()">Sign Out</button>
        </div>
      </aside>
      <main>${content}</main>
    </div>
    ${renderEditShopModalHtml(d)}
    ${renderDeleteShopModalHtml(d)}
  `;
}

function renderEditShopModalHtml(d) {
  if (!d || !editingShopId) return '';
  const s = d.shops.find(x => x.id === editingShopId);
  if (!s) return '';
  const mainCandidates = d.shops.filter(x => !x.is_branch && x.id !== s.id);
  const curParent = s.is_branch ? (s.parent_shop_id || 0) : 0;
  return `
    <div class="adm-modal-bg" onclick="closeEditShopModal()">
      <form class="adm-modal" onclick="event.stopPropagation()" onsubmit="submitEditShopModal(event)">
        <div style="display:flex;justify-content:space-between;align-items:center;margin-bottom:14px">
          <div>
            <div style="font-size:11px;font-weight:800;color:#0284C7">STORE CONFIGURATION (#${s.id})</div>
            <h3 style="margin:2px 0 0">✏️ Edit Store — ${(s.app_label || s.name || '').replace(/</g, '&lt;')}</h3>
          </div>
          <button type="button" class="btn" onclick="closeEditShopModal()">✕</button>
        </div>
        <div class="adm-grid2">
          <div>
            <label class="adm-lbl">Personalized App Label / Store Name</label>
            <input id="ed-label" value="${(s.app_label || s.name || '').replace(/"/g, '&quot;')}" style="width:100%" required>
          </div>
          <div>
            <label class="adm-lbl">Receipt / Order Prefix</label>
            <input id="ed-prefix" value="${(s.prefix || 'JB').replace(/"/g, '&quot;')}" maxlength="10" style="width:100%;text-transform:uppercase" required>
          </div>
        </div>
        <div class="adm-grid2">
          <div>
            <label class="adm-lbl">Owner Full Name</label>
            <input id="ed-owner" value="${(s.owner_name || '').replace(/"/g, '&quot;')}" style="width:100%" required>
          </div>
          <div>
            <label class="adm-lbl">Owner Login Mobile</label>
            <input id="ed-mobile" value="${(s.owner_mobile || s.display_phone || s.phone || '').replace(/"/g, '&quot;')}" style="width:100%" required>
          </div>
        </div>
        <div class="adm-grid2">
          <div>
            <label class="adm-lbl">Shop Contact No. (Printed on Receipt)</label>
            <input id="ed-cphone" value="${(s.contact_phone || s.display_phone || s.owner_mobile || '').replace(/"/g, '&quot;')}" placeholder="e.g. 09171234567" style="width:100%">
          </div>
          <div>
            <label class="adm-lbl">Shop Address (Printed on Receipt)</label>
            <input id="ed-address" value="${(s.address || '').replace(/"/g, '&quot;')}" placeholder="e.g. Unit 2, Poblacion St., Manila" style="width:100%">
          </div>
        </div>
        <div class="adm-grid2">
          <div>
            <label class="adm-lbl">Store Hierarchy Placement</label>
            <select id="ed-parent" style="width:100%">
              <option value="0" ${curParent === 0 ? 'selected' : ''}>🏢 Main Store (Top-Level)</option>
              ${mainCandidates.map(m => `<option value="${m.id}" ${curParent === m.id ? 'selected' : ''}>↳ Branch under ${(m.app_label || m.name || '').replace(/</g, '&lt;')}</option>`).join('')}
            </select>
          </div>
          <div>
            <label class="adm-lbl">Reset Owner PIN / Password (Optional)</label>
            <input id="ed-pass" type="password" placeholder="Leave blank to keep current" style="width:100%">
          </div>
        </div>
        <div class="adm-grid2">
          <div>
            <label class="adm-lbl">Subscription Plan</label>
            <select id="ed-plan" style="width:100%">
              ${d.plans.map(p => `<option value="${p.code}" ${s.plan_code === p.code ? 'selected' : ''}>${p.code === 'trial' ? `${p.name} — Free 14 Days` : `${p.name} (₱${Number(p.monthly_php).toFixed(2)}/mo)`}</option>`).join('')}
            </select>
          </div>
          <div>
            <label class="adm-lbl">Subscription Status</label>
            <select id="ed-status" style="width:100%">
              <option value="active" ${s.subscription_status === 'active' ? 'selected' : ''}>ACTIVE</option>
              <option value="trialing" ${s.subscription_status === 'trialing' ? 'selected' : ''}>TRIALING</option>
              <option value="grace_period" ${s.subscription_status === 'grace_period' ? 'selected' : ''}>GRACE PERIOD</option>
              <option value="expired_readonly" ${s.subscription_status === 'expired_readonly' ? 'selected' : ''}>EXPIRED (READ-ONLY)</option>
            </select>
          </div>
        </div>
        <div class="adm-grid2">
          <div>
            <label class="adm-lbl">Subscription Expiry Date</label>
            <input id="ed-expires" type="date" value="${(s.expires_at || '').slice(0, 10)}" style="width:100%" required>
          </div>
          <div>
            <label class="adm-lbl">Account Access</label>
            <select id="ed-active" style="width:100%">
              <option value="1" ${s.is_active ? 'selected' : ''}>Active (Allowed to Sign In)</option>
              <option value="0" ${!s.is_active ? 'selected' : ''}>Suspended (Blocked)</option>
            </select>
          </div>
        </div>
        <div style="display:flex;justify-content:space-between;align-items:center;margin-top:16px;padding-top:14px;border-top:1px solid #E2E8F0">
          <button type="button" class="btn btn-rose" onclick="editingShopId=null;openDeleteShopModal(${s.id})">🗑️ Delete This Store...</button>
          <div>
            <button type="button" class="btn" onclick="closeEditShopModal()">Cancel</button>
            <button type="submit" class="btn btn-primary">💾 Save Store Changes</button>
          </div>
        </div>
      </form>
    </div>
  `;
}

function renderDeleteShopModalHtml(d) {
  if (!d || !deletingShopId) return '';
  const s = d.shops.find(x => x.id === deletingShopId);
  if (!s) return '';
  const label = (s.app_label || s.name || '').replace(/</g, '&lt;');
  return `
    <div class="adm-modal-bg" onclick="closeDeleteShopModal()">
      <form class="adm-modal" style="max-width:440px;border:2px solid #FECDD3" onclick="event.stopPropagation()" onsubmit="submitDeleteShopModal(event)">
        <div style="font-size:11px;font-weight:800;color:#BE123C;letter-spacing:0.8px">SECURITY CONFIRMATION REQUIRED</div>
        <h3 style="margin:4px 0 8px;color:#9F1239">🗑️ Delete "${label}"?</h3>
        <p style="font-size:13px;color:#334155;margin:0 0 10px;line-height:1.45">
          This will permanently delete <b>${label}</b> (${s.is_branch ? 'Branch Store' : 'Main Store'}) and its <b>${s.orders_count}</b> synced order(s).
          ${(!s.is_branch && s.branch_count > 0) ? `<br><span style="color:#0369A1;font-weight:700">Note: Its ${s.branch_count} linked branch(es) will remain safe and automatically promote a new Main Store.</span>` : ''}
        </p>
        ${deleteErrorMsg ? `<div style="background:#FFF1F2;border:1px solid #FECDD3;color:#BE123C;padding:9px 12px;border-radius:8px;font-size:12px;font-weight:700;margin-bottom:12px">${deleteErrorMsg.replace(/</g, '&lt;')}</div>` : ''}
        <div style="margin-bottom:16px">
          <label class="adm-lbl" style="color:#9F1239">Enter Administrator Password to Confirm Delete *</label>
          <input id="del-adm-pass" type="password" placeholder="Enter Admin Password" style="width:100%;border-color:#FDA4AF" required>
        </div>
        <div style="display:flex;justify-content:flex-end;gap:8px">
          <button type="button" class="btn" onclick="closeDeleteShopModal()">Cancel</button>
          <button type="submit" class="btn btn-rose" style="background:#BE123C;color:#fff;border-color:#BE123C">🗑️ Confirm Permanent Delete</button>
        </div>
      </form>
    </div>
  `;
}

renderRoot();
if (adminToken) fetchOverview();
setInterval(() => { if (adminToken) fetchOverview(); }, 5000);
</script>
</body>
</html>
"""


def wsgi_app(environ: dict[str, Any], start_response: Any) -> list[bytes]:
    """Gunicorn WSGI entrypoint for Render.com deployment."""
    method = environ.get("REQUEST_METHOD", "GET").upper()
    path = environ.get("PATH_INFO", "/")
    qs = parse_qs(environ.get("QUERY_STRING", ""))

    headers: dict[str, str] = {}
    for k, v in environ.items():
        if k.startswith("HTTP_"):
            hname = k[5:].replace("_", "-").title()
            headers[hname] = str(v)
    if "CONTENT_TYPE" in environ:
        headers["Content-Type"] = str(environ["CONTENT_TYPE"])

    try:
        length = int(environ.get("CONTENT_LENGTH") or "0")
    except ValueError:
        length = 0
    body_bytes = environ["wsgi.input"].read(length) if length > 0 and "wsgi.input" in environ else b""

    status_code, resp_headers, resp_body = handle_http_request(method, path, qs, headers, body_bytes)
    reason = {200: "OK", 201: "Created", 401: "Unauthorized", 402: "Payment Required", 403: "Forbidden", 404: "Not Found", 422: "Unprocessable Entity"}.get(status_code, "OK")
    start_response(f"{status_code} {reason}", resp_headers)
    return [resp_body]


_DB_INITIALIZED = False
_DB_INIT_LOCK = threading.Lock()


def ensure_db_ready() -> None:
    global _DB_INITIALIZED
    if _DB_INITIALIZED:
        return
    with _DB_INIT_LOCK:
        if _DB_INITIALIZED:
            return
        init_db()
        _DB_INITIALIZED = True


# Auto-initialize schema when Gunicorn imports this module on Render (never crash worker boot on transient cold-start)
try:
    ensure_db_ready()
except Exception as _boot_err:
    print(f"[WARN] Deferred init_db() at startup ({_boot_err}); will retry on first request.", flush=True)


class LocalHttpHandler(BaseHTTPRequestHandler):
    def log_message(self, fmt: str, *args: Any) -> None:
        print(f"[{utc_now_iso()}] {self.address_string()} - {fmt % args}", flush=True)

    def _dispatch(self) -> None:
        parsed = urlparse(self.path)
        qs = parse_qs(parsed.query)
        headers = {k: v for k, v in self.headers.items()}
        length = int(self.headers.get("Content-Length", "0") or "0")
        body_bytes = self.rfile.read(length) if length > 0 else b""
        status, resp_headers, resp_body = handle_http_request(self.command, parsed.path, qs, headers, body_bytes)
        self.send_response(status)
        for hk, hv in resp_headers:
            self.send_header(hk, hv)
        self.end_headers()
        self.wfile.write(resp_body)

    def do_GET(self) -> None:
        self._dispatch()

    def do_POST(self) -> None:
        self._dispatch()

    def do_OPTIONS(self) -> None:
        self._dispatch()


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "8080"))
    server = ThreadingHTTPServer(("0.0.0.0", port), LocalHttpHandler)
    engine_label = "Neon.tech PostgreSQL" if IS_POSTGRES else "Local SQLite"
    print(f"LaundryExpress POS SaaS Cloud Server ({engine_label}) listening on http://0.0.0.0:{port}", flush=True)
    server.serve_forever()
