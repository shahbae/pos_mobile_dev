import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show appFlavor;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'package:pos_mobile/core/auth/role_access.dart';
import 'package:pos_mobile/data/services/app_identity.dart';
import 'package:pos_mobile/data/services/push_service.dart';
import 'package:pos_mobile/theme/app_theme.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';
import 'package:pos_mobile/presentation/pages/attendance/attendance_page.dart';
import 'package:pos_mobile/presentation/pages/dashboard/dashboard_page.dart';
import 'package:pos_mobile/presentation/pages/login_page.dart';
import 'package:pos_mobile/presentation/widgets/app_update_gate.dart';
import 'package:pos_mobile/presentation/widgets/auto_checkout_watcher.dart';
import 'package:pos_mobile/presentation/widgets/pickup_print_watcher.dart';
import 'package:pos_mobile/presentation/widgets/push_binder.dart';
import 'package:pos_mobile/presentation/widgets/reminder_gate.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Flavor prod membaca .env.prod (API produksi); flavor lain, termasuk
  // `flutter run` tanpa --flavor, membaca .env (API dev).
  await dotenv.load(fileName: appFlavor == 'prod' ? '.env.prod' : '.env');
  await initializeDateFormatting('id_ID', null);
  Intl.defaultLocale = 'id_ID';
  // Sebelum permintaan API pertama: setiap permintaan membawa versi app ini.
  await AppIdentity.load();
  // Notifikasi push (Tahap 4). Tanpa google-services.json (flavor prod
  // sebelum terdaftar) app tetap jalan, hanya tanpa push.
  await PushService.init();
  // Sebelum runApp: harus mendahului pengamat Back milik MaterialApp.
  WidgetsBinding.instance.addObserver(ReminderBackGuard.instance);

  runApp(const ProviderScope(child: MyApp()));
}

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);

    late final Widget page;

    switch (auth.status) {
      case AuthStatus.authenticated:
        // Role absensi-saja (finance) langsung mendarat di halaman Absensi;
        // tidak ada dashboard/menu lain untuknya.
        //
        // Pembaruan biasa ditawarkan sesudah login, bukan di halaman login:
        // orang yang sedang berusaha masuk tidak perlu disodori dialog lebih
        // dulu. Pembaruan WAJIB muncul di keduanya (lihat AppUpdateGate).
        //
        // Tidak ada lagi kunci layar absensi (revisi owner 21 Nov 2026): semua
        // akun langsung masuk. Yang dikunci hanya Buka Shift sampai orangnya
        // absen masuk (ShiftPage + POST /shifts).
        //
        // PushBinder mendaftarkan token notifikasi dan membuka tujuan
        // ketukannya; ia hidup selama sesi ini saja.
        page = PushBinder(
          child: AppUpdateGate(
            offerOptional: true,
            // Absen pulang otomatis → app keluar sendiri (revisi owner 26 Nov 2026).
            child: AutoCheckoutWatcher(
              child: isAttendanceOnly(auth.role)
                  ? const AttendancePage(isRoot: true)
                  // Nota pesanan web keluar otomatis di HP kasir (PU13).
                  : const PickupPrintWatcher(child: DashboardPage()),
            ),
          ),
        );
        break;

      case AuthStatus.unauthenticated:
        page = const AppUpdateGate(child: LoginPage());
        break;

      case AuthStatus.unknown:
        page = const Scaffold(body: Center(child: CircularProgressIndicator()));
        break;
    }

    return MaterialApp(
      key: ValueKey(auth.status),
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      // Blok reminder di atas seluruh halaman, termasuk dialog.
      builder: auth.status == AuthStatus.authenticated
          ? (_, child) => ReminderGate(child: child ?? const SizedBox.shrink())
          : null,
      home: page,
    );
  }
}
