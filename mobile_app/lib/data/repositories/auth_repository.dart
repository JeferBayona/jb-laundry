import 'dart:convert';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/models/shop_and_user.dart';
import '../services/api_client_service.dart';

class AuthSession {
  const AuthSession({required this.user, required this.shop});
  final UserAccount user;
  final ShopProfile shop;
}

class AuthRepository {
  AuthRepository({required ApiClientService apiClient})
      : _apiClient = apiClient;

  final ApiClientService _apiClient;

  static const String _kUserPref = 'jb_cached_user_json';
  static const String _kShopPref = 'jb_cached_shop_json';

  Future<AuthSession?> restoreCachedSession() async {
    final prefs = await SharedPreferences.getInstance();
    final userRaw = prefs.getString(_kUserPref);
    final shopRaw = prefs.getString(_kShopPref);
    if (userRaw == null || shopRaw == null) return null;

    return AuthSession(
      user: UserAccount.fromJson(jsonDecode(userRaw) as Map<String, dynamic>),
      shop: ShopProfile.fromJson(jsonDecode(shopRaw) as Map<String, dynamic>),
    );
  }

  Future<AuthSession> login({
    required String mobile,
    required String password,
  }) async {
    final res = await _apiClient.postJson(
      '/auth/login',
      <String, dynamic>{
        'mobile': mobile.trim(),
        'password': password,
        'device_name': 'jb-laundry-android',
      },
    );

    final token = (res['token'] as String?) ?? '';
    await _apiClient.saveAuthToken(token);

    final user = UserAccount.fromJson(res['user'] as Map<String, dynamic>);
    final shop = ShopProfile.fromJson(
      res['shop'] as Map<String, dynamic>,
      subscriptionJson: res['subscription'] as Map<String, dynamic>?,
    );

    await _persistSession(user, shop);
    return AuthSession(user: user, shop: shop);
  }

  Future<AuthSession> registerShop({
    required String shopName,
    required String ownerName,
    required String mobile,
    required String password,
    required String currencyCode,
    required String defaultLocale,
    String? address,
  }) async {
    final res = await _apiClient.postJson(
      '/auth/register-shop',
      <String, dynamic>{
        'shop_name': shopName.trim(),
        'owner_name': ownerName.trim(),
        'mobile': mobile.trim(),
        'password': password,
        'currency_code': currencyCode,
        'default_locale': defaultLocale,
        'address': address?.trim(),
        'device_name': 'jb-laundry-android',
      },
    );

    final token = (res['token'] as String?) ?? '';
    await _apiClient.saveAuthToken(token);

    final user = UserAccount.fromJson(res['user'] as Map<String, dynamic>);
    final shop = ShopProfile.fromJson(
      res['shop'] as Map<String, dynamic>,
      subscriptionJson: res['subscription'] as Map<String, dynamic>?,
    );

    await _persistSession(user, shop);
    return AuthSession(user: user, shop: shop);
  }

  /// Enables immediate local evaluation or offline shop onboarding when internet is unavailable.
  Future<AuthSession> startOfflineLocalShopSession({
    required String shopName,
    required String ownerName,
    required String mobile,
    required String currencyCode,
    required String locale,
    UserRole role = UserRole.owner,
  }) async {
    final user = UserAccount(
      id: 1,
      shopId: 1,
      name: ownerName,
      mobile: mobile,
      role: role,
      locale: locale,
    );
    final shop = ShopProfile(
      id: 1,
      name: shopName,
      phone: mobile,
      currencyCode: currencyCode,
      currencyDecimals: currencyCode == 'OMR' ? 3 : 2,
      vatRate: currencyCode == 'OMR' ? 5.0 : 12.0,
      defaultLocale: locale,
    );
    await _persistSession(user, shop);
    return AuthSession(user: user, shop: shop);
  }

  Future<void> requestPasswordReset(String mobile) async {
    await _apiClient.postJson(
      '/auth/forgot-password',
      <String, dynamic>{'mobile': mobile.trim()},
    );
  }

  Future<void> updateCachedShop(ShopProfile shop) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kShopPref, jsonEncode(shop.toJson()));
  }

  Future<void> logout() async {
    try {
      await _apiClient.postJson('/auth/logout', <String, dynamic>{});
    } catch (_) {
      // Ignore network errors during local sign-out
    }
    await _apiClient.clearAuthToken();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_kUserPref);
    await prefs.remove(_kShopPref);
  }

  Future<void> _persistSession(UserAccount user, ShopProfile shop) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kUserPref, jsonEncode(user.toJson()));
    await prefs.setString(_kShopPref, jsonEncode(shop.toJson()));
  }
}
