import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/repositories/kitchen_repository.dart';
import 'package:pos_mobile/data/services/printer_prefs.dart';
import 'package:pos_mobile/presentation/providers/kitchen_provider.dart';
import 'package:pos_mobile/presentation/providers/pickup_print_provider.dart';
import 'package:pos_mobile/theme/app_theme.dart';

/// Nota pesanan web keluar sendiri dari printer kasir begitu penyaji menekan
/// Siap (PU13), di layar mana pun kasirnya sedang berada. Selama HP ini
/// bertugas kasir, sambungan Monitoring dijaga hidup; HP lain tidak membuka
/// apa-apa.
class PickupPrintWatcher extends ConsumerStatefulWidget {
  final Widget child;
  const PickupPrintWatcher({super.key, required this.child});

  @override
  ConsumerState<PickupPrintWatcher> createState() => _PickupPrintWatcherState();
}

class _PickupPrintWatcherState extends ConsumerState<PickupPrintWatcher> with WidgetsBindingObserver {
  /// Jeda sebelum meminta jatah: di HP yang memegang dua tugas, kartu berubah
  /// Siap di layar sedikit lebih dulu daripada di server.
  static const _settle = Duration(seconds: 1);
  static const _retry = Duration(seconds: 15);

  late final PickupAutoPrinter _printer;
  KitchenDisplayNotifier? _started;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _printer = PickupAutoPrinter(
      hasPrinter: () async => (await PrinterPrefs.getMac())?.isNotEmpty ?? false,
      claim: (id) => ref.read(kitchenRepositoryProvider).claimPickupPrint(id, ref.read(pickupPrintDeviceProvider)),
      print: (o) => ref.read(webPickupPrinterProvider)(o),
      onResult: _tell,
    );
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) _started?.start();
  }

  void _schedule(Duration wait) {
    _timer?.cancel();
    _timer = Timer(wait, _run);
  }

  Future<void> _run() async {
    if (!mounted || !ref.read(printsWebPickupProvider)) return;
    final here = ref.read(pickupPrintedHereProvider);
    final orders = ref.read(kitchenDisplayProvider).orders.where((o) => !here.contains(o.id)).toList();
    final again = await _printer.run(orders);
    if (again && mounted && !(_timer?.isActive ?? false)) _schedule(_retry);
  }

  void _tell(KitchenOrder order, String? error) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(error ?? 'Nota ${webPickupBanner(order)} tercetak.'),
        backgroundColor: error == null ? AppTheme.brandGreenDark : AppTheme.danger,
        duration: Duration(seconds: error == null ? 4 : 10),
      ));
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(printsWebPickupProvider)) {
      _started = null;
      _timer?.cancel();
      return widget.child;
    }
    // Notifier baru (pertama kali atau pindah cabang) belum tersambung.
    final notifier = ref.watch(kitchenDisplayProvider.notifier);
    if (!identical(notifier, _started)) {
      _started = notifier;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && identical(notifier, _started)) notifier.start();
      });
    }
    ref.listen<KitchenDisplayState>(kitchenDisplayProvider, (_, next) {
      if (next.orders.any((o) => o.needsPickupPrint)) _schedule(_settle);
    });
    return widget.child;
  }
}
