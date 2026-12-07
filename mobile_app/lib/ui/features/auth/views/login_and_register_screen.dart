import 'package:flutter/material.dart';
import '../../../../l10n/app_localizations.dart';
import '../view_models/app_session_view_model.dart';

class LoginAndRegisterScreen extends StatefulWidget {
  const LoginAndRegisterScreen({super.key, required this.sessionVm});

  final AppSessionViewModel sessionVm;

  @override
  State<LoginAndRegisterScreen> createState() => _LoginAndRegisterScreenState();
}

class _LoginAndRegisterScreenState extends State<LoginAndRegisterScreen> {
  bool _isRegisterMode = false;
  final _shopNameCtrl = TextEditingController();
  final _ownerNameCtrl = TextEditingController();
  final _mobileCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  String _selectedCurrency = 'PHP';
  String _selectedLocale = 'en';

  @override
  void dispose() {
    _shopNameCtrl.dispose();
    _ownerNameCtrl.dispose();
    _mobileCtrl.dispose();
    _passwordCtrl.dispose();
    _addressCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 480),
              child: ListenableBuilder(
                listenable: widget.sessionVm,
                builder: (context, _) {
                  return Card(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: <Widget>[
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: <Widget>[
                              const Text(
                                'JB TECHNOLOGIES LLC',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.1,
                                  color: Color(0xFF0284C7),
                                ),
                              ),
                              SegmentedButton<String>(
                                segments: const <ButtonSegment<String>>[
                                  ButtonSegment<String>(
                                    value: 'en',
                                    label: Text('EN'),
                                  ),
                                  ButtonSegment<String>(
                                    value: 'ar',
                                    label: Text('عربي'),
                                  ),
                                ],
                                selected: <String>{
                                  widget.sessionVm.locale.languageCode,
                                },
                                onSelectionChanged: (s) {
                                  _selectedLocale = s.first;
                                  widget.sessionVm
                                      .setLocale(Locale(_selectedLocale));
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Text(
                            _isRegisterMode
                                ? l10n.registerShopTitle
                                : l10n.loginTitle,
                            style: Theme.of(context)
                                .textTheme
                                .headlineSmall
                                ?.copyWith(fontWeight: FontWeight.w800),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            l10n.appTagline,
                            style: const TextStyle(color: Color(0xFF64748B)),
                          ),
                          const SizedBox(height: 24),
                          if (widget.sessionVm.errorMessage != null) ...<Widget>[
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: const Color(0xFFFFF1F2),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                widget.sessionVm.errorMessage!,
                                style: const TextStyle(
                                  color: Color(0xFFBE123C),
                                  fontSize: 13,
                                ),
                              ),
                            ),
                            const SizedBox(height: 16),
                          ],
                          if (_isRegisterMode) ...<Widget>[
                            TextField(
                              controller: _shopNameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Laundry Shop Name',
                                prefixIcon: Icon(Icons.storefront_outlined),
                              ),
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _ownerNameCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Shop Owner Full Name',
                                prefixIcon: Icon(Icons.person_outline),
                              ),
                            ),
                            const SizedBox(height: 14),
                          ],
                          TextField(
                            controller: _mobileCtrl,
                            keyboardType: TextInputType.phone,
                            decoration: InputDecoration(
                              labelText: l10n.mobileNumber,
                              prefixIcon: const Icon(Icons.phone_android),
                            ),
                          ),
                          const SizedBox(height: 14),
                          TextField(
                            controller: _passwordCtrl,
                            obscureText: true,
                            decoration: InputDecoration(
                              labelText: l10n.password,
                              prefixIcon: const Icon(Icons.lock_outline),
                            ),
                          ),
                          if (_isRegisterMode) ...<Widget>[
                            const SizedBox(height: 14),
                            DropdownButtonFormField<String>(
                              value: _selectedCurrency,
                              decoration: const InputDecoration(
                                labelText: 'Shop Currency',
                                prefixIcon: Icon(Icons.payments_outlined),
                              ),
                              items: const <DropdownMenuItem<String>>[
                                DropdownMenuItem(
                                  value: 'PHP',
                                  child: Text('PHP (₱ — Philippine Peso)'),
                                ),
                                DropdownMenuItem(
                                  value: 'OMR',
                                  child: Text('OMR (Omani Rial — 3 Decimals)'),
                                ),
                                DropdownMenuItem(
                                  value: 'USD',
                                  child: Text('USD (\$ — US Dollar)'),
                                ),
                                DropdownMenuItem(
                                  value: 'AED',
                                  child: Text('AED (UAE Dirham)'),
                                ),
                                DropdownMenuItem(
                                  value: 'SAR',
                                  child: Text('SAR (Saudi Riyal)'),
                                ),
                              ],
                              onChanged: (val) {
                                if (val != null) {
                                  setState(() => _selectedCurrency = val);
                                }
                              },
                            ),
                            const SizedBox(height: 14),
                            TextField(
                              controller: _addressCtrl,
                              decoration: const InputDecoration(
                                labelText: 'Shop Address (Optional)',
                                prefixIcon: Icon(Icons.location_on_outlined),
                              ),
                            ),
                          ],
                          const SizedBox(height: 22),
                          FilledButton(
                            onPressed: widget.sessionVm.isBusy
                                ? null
                                : _handlePrimarySubmit,
                            child: widget.sessionVm.isBusy
                                ? const SizedBox(
                                    height: 22,
                                    width: 22,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(
                                    _isRegisterMode
                                        ? l10n.registerShopTitle
                                        : l10n.signIn,
                                  ),
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: () => widget.sessionVm.quickOfflineStart(
                              currencyCode: _selectedCurrency,
                              locale: widget.sessionVm.locale.languageCode,
                            ),
                            icon: const Icon(Icons.offline_bolt_outlined),
                            label: const Text(
                              'Instant Offline POS Mode (No Internet Needed)',
                            ),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(50),
                            ),
                          ),
                          const SizedBox(height: 12),
                          TextButton(
                            onPressed: () => setState(
                              () => _isRegisterMode = !_isRegisterMode,
                            ),
                            child: Text(
                              _isRegisterMode
                                  ? 'Already have a shop account? Sign In'
                                  : 'New laundry business? Start Free Trial',
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _handlePrimarySubmit() async {
    if (_isRegisterMode) {
      if (_shopNameCtrl.text.trim().isEmpty ||
          _ownerNameCtrl.text.trim().isEmpty ||
          _mobileCtrl.text.trim().isEmpty ||
          _passwordCtrl.text.isEmpty) {
        return;
      }
      await widget.sessionVm.registerNewShop(
        shopName: _shopNameCtrl.text,
        ownerName: _ownerNameCtrl.text,
        mobile: _mobileCtrl.text,
        password: _passwordCtrl.text,
        currencyCode: _selectedCurrency,
        defaultLocale: widget.sessionVm.locale.languageCode,
        address: _addressCtrl.text,
      );
    } else {
      if (_mobileCtrl.text.trim().isEmpty || _passwordCtrl.text.isEmpty) return;
      await widget.sessionVm.signIn(_mobileCtrl.text, _passwordCtrl.text);
    }
  }
}
