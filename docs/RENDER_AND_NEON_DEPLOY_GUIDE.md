# Free 24/7 SaaS Deployment Guide: Neon.tech (PostgreSQL) + Render.com

Follow these 4 steps (~10 minutes, **$0/month**) to put **LaundryExpress POS** permanently online and build your commercial subscription-locked `JBLaundry.apk`.

---

## Step 1: Create Your Free Neon.tech PostgreSQL Database (2 minutes)
1. Go to https://neon.tech and sign up for free (no credit card required).
2. Click **New Project** $\rightarrow$ Name it `jb-laundry-db` $\rightarrow$ Click **Create Project**.
3. Copy the **Pooled Connection String** shown on your dashboard (looks like):
   ```text
   postgresql://neondb_owner:xxxxxx@ep-xxxx-pooler.ap-southeast-1.aws.neon.tech/neondb?sslmode=require
   ```

---

## Step 2: Push This Project to a Private GitHub Repository (2 minutes)
1. Go to https://github.com/new and create a **Private** repository named `jb-laundry`.
2. Open PowerShell on your PC and run:
   ```powershell
   cd C:\Users\ACER\.gemini\antigravity\scratch\jb-laundry
   git remote add origin https://github.com/<YOUR_GITHUB_USERNAME>/jb-laundry.git
   git branch -M main
   git push -u origin main
   ```

---

## Step 3: Deploy Free Web Server on Render.com via `render.yaml` (3 minutes)
1. Go to https://render.com and sign in with your **GitHub** account.
2. Click **New +** $\rightarrow$ **Blueprint** $\rightarrow$ select your `jb-laundry` repository.
3. Render automatically reads `render.yaml` and asks for two values:
   - **`DATABASE_URL`**: Paste your **Neon.tech** connection string from Step 1.
   - **`ADMIN_PASSWORD`**: Choose a strong password for your JB Technologies Admin Portal (e.g., `MyStrongJBPass2026!`).
4. Click **Apply / Deploy**.
5. In ~45 seconds, Render gives you a permanent HTTPS URL such as:
   `https://jb-laundry-cloud.onrender.com`
   - **Your Private SaaS Admin Console:** `https://jb-laundry-cloud.onrender.com/admin`
   - Sign in with `admin@jbtechnologies.com` and your `ADMIN_PASSWORD`.

---

## Step 4: Build Your Commercial Subscription-Locked `JBLaundry.apk` (1 minute)
Now lock your live Render HTTPS URL into the Android APK (this also hides all developer test buttons, locks the server URL, and enforces offline subscription expiry dates):

```powershell
cd C:\Users\ACER\.gemini\antigravity\scratch\jb-laundry
.\build_production_apk.ps1 -CloudUrl "https://jb-laundry-cloud.onrender.com"
```

Optional — push the updated `dist/JBLaundry.apk` back to GitHub so shop owners can download it directly from `https://jb-laundry-cloud.onrender.com/download-apk`:
```powershell
git add dist/JBLaundry.apk android_apk_build/assets/jblaundry.html
git commit -m "Lock production cloud URL into JBLaundry.apk"
git push
```

### How You Sell to Laundry Shop Owners From Day 1
1. Send your customer `https://jb-laundry-cloud.onrender.com/download-apk` (or `C:\Users\ACER\Downloads\JBLaundry.apk`).
2. Either let them tap **Register New Shop** in the app (automatic **14-day Free Trial**), **or** create their shop account inside `https://jb-laundry-cloud.onrender.com/admin` (**Onboard Shops & Plans**) and hand them their **Mobile Number + PIN/Password**.
3. When they pay their monthly or annual subscription, open `/admin` and click **`+1 Mo`** or **`+1 Yr`**. If they stop paying, their app automatically enters **Expired — Read-Only Mode** after the 7-day grace period.
