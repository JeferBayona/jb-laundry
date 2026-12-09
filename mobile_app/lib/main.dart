import 'package:flutter/material.dart';
import 'data/repositories/auth_repository.dart';
import 'data/repositories/laundry_repository.dart';
import 'data/services/api_client_service.dart';
import 'data/services/local_database_service.dart';
import 'data/services/receipt_printer_service.dart';
import 'data/services/sync_engine_service.dart';
import 'l10n/app_localizations.dart';
import 'ui/core/adaptive_shell_screen.dart';
import 'ui/core/app_theme.dart';
import 'ui/features/auth/view_models/app_session_view_model.dart';
import 'ui/features/auth/views/login_and_register_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final localDb = LocalDatabaseService();
  await localDb.database;

  final apiClient = ApiClientService();
  final syncEngine = SyncEngineService(
    localDb: localDb,
    apiClient: apiClient,
  );
  await syncEngine.initialize();

  final authRepository = AuthRepository(apiClient: apiClient);
  final laundryRepository = LaundryRepository(
    localDb: localDb,
    apiClient: apiClient,
    syncEngine: syncEngine,
  );
  final printerService = ReceiptPrinterService();

  final sessionVm = AppSessionViewModel(authRepository: authRepository);
  await sessionVm.initialize();

  runApp(
    JbLaundryApp(
      sessionVm: sessionVm,
      laundryRepository: laundryRepository,
      syncEngine: syncEngine,
      printerService: printerService,
    ),
  );
}

class JbLaundryApp extends StatelessWidget {
  const JbLaundryApp({
    super.key,
    required this.sessionVm,
    required this.laundryRepository,
    required this.syncEngine,
    required this.printerService,
  });

  final AppSessionViewModel sessionVm;
  final LaundryRepository laundryRepository;
  final SyncEngineService syncEngine;
  final ReceiptPrinterService printerService;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: sessionVm,
      builder: (context, _) {
        return MaterialApp(
          title: 'LaundryExpress POS',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.lightTheme(),
          locale: sessionVm.locale,
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: sessionVm.isAuthenticated
              ? AdaptiveShellScreen(
                  sessionVm: sessionVm,
                  repository: laundryRepository,
                  syncEngine: syncEngine,
                  printerService: printerService,
                )
              : LoginAndRegisterScreen(sessionVm: sessionVm),
        );
      },
    );
  }
}
