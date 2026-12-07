import 'package:flutter/foundation.dart';
import '../../../../data/repositories/laundry_repository.dart';
import '../../../../domain/models/customer_and_catalog.dart';
import '../../../../domain/models/order_and_payment.dart';
import '../../../../domain/models/shop_and_user.dart';
import '../../../../domain/use_cases/billing_calculator.dart';

class PosBillingViewModel extends ChangeNotifier {
  PosBillingViewModel({required LaundryRepository repository})
      : _repository = repository;

  final LaundryRepository _repository;
  final BillingCalculator _calculator = const BillingCalculator();

  List<CatalogPriceItem> _catalog = <CatalogPriceItem>[];
  final List<OrderLineItem> _cart = <OrderLineItem>[];
  CustomerModel? _selectedCustomer;
  String _walkInName = '';
  String _walkInMobile = '';
  String _discountType = 'fixed'; // 'fixed' | 'percentage'
  double _discountValue = 0.0;
  String _paymentMode = 'full'; // 'full' | 'partial' | 'pay_later'
  double _partialAmount = 0.0;
  String _paymentMethod = 'cash';
  int _collectionDaysOffset = 1;
  String _specialInstructions = '';
  bool _isSaving = false;

  List<CatalogPriceItem> get catalog => List.unmodifiable(_catalog);
  List<OrderLineItem> get cart => List.unmodifiable(_cart);
  CustomerModel? get selectedCustomer => _selectedCustomer;
  String get discountType => _discountType;
  double get discountValue => _discountValue;
  String get paymentMode => _paymentMode;
  double get partialAmount => _partialAmount;
  String get paymentMethod => _paymentMethod;
  int get collectionDaysOffset => _collectionDaysOffset;
  bool get isSaving => _isSaving;

  Future<void> loadCatalog() async {
    _catalog = await _repository.getCatalog();
    notifyListeners();
  }

  void selectCustomer(CustomerModel? customer) {
    _selectedCustomer = customer;
    notifyListeners();
  }

  void setWalkInDetails({String? name, String? mobile}) {
    if (name != null) _walkInName = name;
    if (mobile != null) _walkInMobile = mobile;
    notifyListeners();
  }

  void addOrIncrementItem(CatalogPriceItem item, {double step = 1.0}) {
    final idx = _cart.indexWhere((c) => c.catalogPriceId == item.id);
    if (idx >= 0) {
      final existing = _cart[idx];
      final newQty = existing.quantity + step;
      _cart[idx] = existing.copyWith(
        quantity: newQty,
        lineTotal: newQty * existing.unitRate,
      );
    } else {
      _cart.add(
        OrderLineItem(
          catalogPriceId: item.id,
          garmentName: item.garmentNameEn,
          serviceName: item.serviceNameEn,
          pricingUnit: item.pricingUnit,
          quantity: step,
          unitRate: item.rate,
          lineTotal: step * item.rate,
        ),
      );
    }
    notifyListeners();
  }

  void setItemQuantity(int catalogPriceId, double quantity) {
    final idx = _cart.indexWhere((c) => c.catalogPriceId == catalogPriceId);
    if (idx < 0) return;
    if (quantity <= 0) {
      _cart.removeAt(idx);
    } else {
      final existing = _cart[idx];
      _cart[idx] = existing.copyWith(
        quantity: quantity,
        lineTotal: quantity * existing.unitRate,
      );
    }
    notifyListeners();
  }

  void decrementItem(int catalogPriceId, {double step = 1.0}) {
    final idx = _cart.indexWhere((c) => c.catalogPriceId == catalogPriceId);
    if (idx < 0) return;
    final nextQty = _cart[idx].quantity - step;
    setItemQuantity(catalogPriceId, nextQty);
  }

  void setDiscount({required String type, required double value}) {
    _discountType = type;
    _discountValue = value;
    notifyListeners();
  }

  void setPaymentMode(String mode) {
    _paymentMode = mode;
    notifyListeners();
  }

  void setPartialAmount(double amount) {
    _partialAmount = amount;
    notifyListeners();
  }

  void setPaymentMethod(String method) {
    _paymentMethod = method;
    notifyListeners();
  }

  void setCollectionDaysOffset(int days) {
    _collectionDaysOffset = days;
    notifyListeners();
  }

  void setSpecialInstructions(String notes) {
    _specialInstructions = notes;
  }

  BillingComputation previewTotals(ShopProfile shop) {
    return _calculator.compute(
      rawItems: _cart,
      discountType: _discountType,
      discountValue: _discountValue,
      vatEnabled: shop.vatEnabled,
      vatRate: shop.vatRate,
      paymentMode: _paymentMode,
      enteredPaid: _partialAmount,
      decimals: shop.currencyDecimals,
    );
  }

  void clearCart() {
    _cart.clear();
    _selectedCustomer = null;
    _walkInName = '';
    _walkInMobile = '';
    _discountValue = 0.0;
    _paymentMode = 'full';
    _partialAmount = 0.0;
    _specialInstructions = '';
    notifyListeners();
  }

  Future<LaundryOrderModel> checkout(ShopProfile shop) async {
    _isSaving = true;
    notifyListeners();
    try {
      final order = await _repository.createPosOrder(
        shop: shop,
        customer: _selectedCustomer,
        walkInName: _walkInName,
        walkInMobile: _walkInMobile,
        items: List<OrderLineItem>.from(_cart),
        discountType: _discountType,
        discountValue: _discountValue,
        paymentMode: _paymentMode,
        enteredPaid: _partialAmount,
        paymentMethod: _paymentMethod,
        expectedCollectionAt:
            DateTime.now().add(Duration(days: _collectionDaysOffset)),
        specialInstructions:
            _specialInstructions.trim().isEmpty ? null : _specialInstructions.trim(),
      );
      clearCart();
      return order;
    } finally {
      _isSaving = false;
      notifyListeners();
    }
  }
}
