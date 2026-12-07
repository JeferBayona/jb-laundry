import 'package:flutter/material.dart';
import '../../../../data/repositories/auth_repository.dart';
import '../../../../domain/models/shop_and_user.dart';

class AppSessionViewModel extends ChangeNotifier {
  AppSessionViewModel({required AuthRepository authRepository})
      : _authRepository = authRepository;

  final AuthRepository _authRepository;

  UserAccount? _currentUser;
  ShopProfile? _currentShop;
  Locale _locale = const Locale('en');
  bool _isBusy = false;
  String? _errorMessage;

  UserAccount? get currentUser => _currentUser;
  ShopProfile? get currentShop => _currentShop;
  Locale get locale => _locale;
  bool get isBusy => _isBusy;
  String? get errorMessage => _errorMessage;
  bool get isAuthenticated => _currentUser != null && _currentShop != null;

  Future<void> initialize() async {
    final restored = await _authRepository.restoreCachedSession();
    if (restored != null) {
      _currentUser = restored.user;
      _currentShop = restored.shop;
      _locale = Locale(restored.shop.defaultLocale);
      notifyListeners();
    }
  }

  void setLocale(Locale newLocale) {
    _locale = newLocale;
    if (_currentShop != null) {
      _currentShop = _currentShop!.copyWith(
        defaultLocale: newLocale.languageCode,
      );
      _authRepository.updateCachedShop(_currentShop!);
    }
    notifyListeners();
  }

  Future<bool> signIn(String mobile, String password) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final session = await _authRepository.login(
        mobile: mobile,
        password: password,
      );
      _currentUser = session.user;
      _currentShop = session.shop;
      _locale = Locale(session.user.locale);
      return true;
    } catch (e) {
      _errorMessage = e.toString();
      return false;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<bool> registerNewShop({
    required String shopName,
    required String ownerName,
    required String mobile,
    required String password,
    required String currencyCode,
    required String defaultLocale,
    String? address,
  }) async {
    _isBusy = true;
    _errorMessage = null;
    notifyListeners();
    try {
      final session = await _authRepository.registerShop(
        shopName: shopName,
        ownerName: ownerName,
        mobile: mobile,
        password: password,
        currencyCode: currencyCode,
        defaultLocale: defaultLocale,
        address: address,
      );
      _currentUser = session.user;
      _currentShop = session.shop;
      _locale = Locale(defaultLocale);
      return true;
    } catch (_) {
      // Fallback seamlessly to offline-first local provisioning when internet/VPS is unreachable
      final offlineSession = await _authRepository.startOfflineLocalShopSession(
        shopName: shopName,
        ownerName: ownerName,
        mobile: mobile,
        currencyCode: currencyCode,
        locale: defaultLocale,
      );
      _currentUser = offlineSession.user;
      _currentShop = offlineSession.shop;
      _locale = Locale(defaultLocale);
      return true;
    } finally {
      _isBusy = false;
      notifyListeners();
    }
  }

  Future<void> quickOfflineStart({
    String currencyCode = 'PHP',
    String locale = 'en',
    UserRole role = UserRole.owner,
  }) async {
    final session = await _authRepository.startOfflineLocalShopSession(
      shopName: 'JB Laundry Express',
      ownerName: 'Shop Owner',
      mobile: '+639170000001',
      currencyCode: currencyCode,
      locale: locale,
      role: role,
    );
    _currentUser = session.user;
    _currentShop = session.shop;
    _locale = Locale(locale);
    notifyListeners();
  }

  Future<void> updateShopSettings(ShopProfile updated) async {
    _currentShop = updated;
    await _authRepository.updateCachedShop(updated);
    notifyListeners();
  }

  Future<void> signOut() async {
    await _authRepository.logout();
    _currentUser = null;
    _currentShop = null;
    notifyListeners();
  }
}
