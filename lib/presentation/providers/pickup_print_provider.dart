import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:pos_mobile/core/auth/role_access.dart';
import 'package:pos_mobile/data/models/attendance_model.dart';
import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/models/my_day_model.dart';
import 'package:pos_mobile/data/repositories/kitchen_repository.dart';
import 'package:pos_mobile/data/repositories/receipt_repository.dart';
import 'package:pos_mobile/data/services/printer_prefs.dart';
import 'package:pos_mobile/presentation/providers/attendance_provider.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';
import 'package:pos_mobile/presentation/providers/printer_provider.dart';

/// Pesanan web yang sudah dicetak dari HP ini. Menutup jeda sebelum server
/// mengabarkan `printed`, dan tetap berlaku bila laporannya gagal terkirim.
final pickupPrintedHereProvider = StateProvider<Set<int>>((ref) => const {});

/// Penanda HP ini untuk jatah cetak (PU13). Cukup unik selama app berjalan;
/// sesudah app dibuka ulang jatah lama kedaluwarsa sendiri di server.
final pickupPrintDeviceProvider = Provider<String>((ref) {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
});

/// Kepala nota pesanan web: "WEB PICKUP P012".
String webPickupBanner(KitchenOrder order) {
  final no = order.pickup?.orderNo ?? '';
  return no.isEmpty ? 'WEB PICKUP' : 'WEB PICKUP $no';
}

/// Baris di bawah kepala: nama pemesan dan jam ambil.
List<String> webPickupBannerLines(KitchenOrder order) {
  final p = order.pickup;
  final at = p?.pickupAt?.toLocal();
  final name = (p?.customerName.isNotEmpty ?? false) ? p!.customerName : order.customerName;
  return [
    if (name.isNotEmpty) name,
    if (at != null) 'Ambil ${at.hour.toString().padLeft(2, '0')}.${at.minute.toString().padLeft(2, '0')}',
  ];
}

/// Cetak nota pesanan web ke printer yang dipilih di Pengaturan, lalu lapor ke
/// server supaya HP lain tidak ikut mencetak. Mengembalikan null bila tercetak,
/// selain itu kalimat untuk kasir.
Future<String?> printWebPickupReceipt(Ref ref, KitchenOrder order) async {
  final err = await _print(ref, order);
  final ok = err == null;
  if (ok) {
    final here = ref.read(pickupPrintedHereProvider.notifier);
    here.state = {...here.state, order.id};
  }
  unawaited(_report(ref.read(kitchenRepositoryProvider), order.pickup?.id, ref.read(pickupPrintDeviceProvider), ok));
  return err;
}

/// Laporan yang hilang membuat HP kasir lain mencetak lagi, jadi dicoba
/// beberapa kali.
Future<void> _report(KitchenRepository repo, int? pickupId, String device, bool printed) async {
  if (pickupId == null) return;
  for (var i = 0; i < 4; i++) {
    try {
      await repo.finishPickupPrint(pickupId, device, printed: printed);
      return;
    } catch (_) {
      await Future<void>.delayed(Duration(seconds: 2 << i));
    }
  }
}

Future<String?> _print(Ref ref, KitchenOrder order) async {
  final mac = await PrinterPrefs.getMac();
  if (mac == null || mac.isEmpty) {
    return 'Printer belum dipilih. Atur di Pengaturan > Printer, lalu tekan Cetak nota.';
  }
  final name = await PrinterPrefs.getName() ?? 'Printer';
  try {
    final receipt = await ref.read(receiptRepositoryProvider).getReceipt(order.invoiceNo);
    final ok = await ref.read(printerProvider.notifier).connectAndPrint(
          mac: mac,
          name: name,
          receipt: receipt,
          banner: webPickupBanner(order),
          bannerLines: webPickupBannerLines(order),
        );
    return ok ? null : 'Nota ${webPickupBanner(order)} gagal dicetak. Periksa printer, lalu tekan Cetak nota.';
  } catch (e) {
    return 'Nota ${webPickupBanner(order)} gagal dicetak: $e';
  }
}

/// Pemicu dari layar (WidgetRef) — membungkus [printWebPickupReceipt].
final webPickupPrinterProvider = Provider<Future<String?> Function(KitchenOrder)>((ref) {
  return (order) => printWebPickupReceipt(ref, order);
});

/// Kartu ini perlu tombol Cetak nota: Siap dan belum tercetak di mana pun.
bool showPickupPrintButton(KitchenOrder order, Set<int> printedHere) => order.needsPickupPrint && !printedHere.contains(order.id);

/// HP ini mencetak nota pesanan web otomatis (PU13)? Hanya HP yang bertugas
/// kasir di cabang aktif: menurut jadwal, posisi lembur, atau tugas kasir yang
/// diterima dari rekan yang izin keluar. Karyawan tanpa jadwal di cabang itu
/// tetap boleh membuka kasir, jadi ikut; owner, SPV, dan leader hanya bila
/// memang terjadwal kasir. Selama tugas belum terbaca: tidak.
bool printsWebPickup({required Iterable<String> held, required MyDay? day, required int? branchId}) {
  if (day == null || branchId == null) return false;
  final duties = day.monitoringDutiesAtBranch(branchId);
  if (duties.isNotEmpty) return duties.any(ScheduleDuty.holdsCashier);
  return isDutyGated(held) && !(day.handoverAtBranch(branchId)?.isHandedOver ?? false);
}

final printsWebPickupProvider = Provider<bool>((ref) {
  final auth = ref.watch(authProvider);
  return printsWebPickup(held: auth.held, day: ref.watch(myDayProvider).valueOrNull, branchId: auth.branchId);
});

/// Tombol "Tidak bisa dibuat" di Monitoring dan pita antrean: tugas kasirnya
/// dinilai sama dengan pencetak nota ([printsWebPickup]).
final canMarkPickupFailedProvider = Provider<bool>((ref) {
  final held = ref.watch(authProvider.select((s) => s.held));
  return canMarkPickupFailed(held, onCashierDuty: ref.watch(printsWebPickupProvider));
});

/// Mencetak pesanan web yang Siap, satu per satu dan sekali saja per pesanan.
/// Server memberi jatah ke satu HP; yang tidak mendapat jatah tidak mencetak.
class PickupAutoPrinter {
  PickupAutoPrinter({required this.hasPrinter, required this.claim, required this.print, required this.onResult});

  final Future<bool> Function() hasPrinter;
  final Future<bool> Function(int pickupId) claim;
  final Future<String?> Function(KitchenOrder order) print;
  final void Function(KitchenOrder order, String? error) onResult;

  /// Sudah dicoba dari HP ini, berhasil atau gagal. Yang gagal tidak diulang
  /// sendiri: kasir menekan Cetak nota sesudah printernya beres.
  final _tried = <int>{};
  bool _busy = false;

  bool _waiting(KitchenOrder o) => o.needsPickupPrint && !_tried.contains(o.id);

  /// true bila masih ada pesanan yang belum bisa diputuskan (jatah sedang
  /// dipegang HP lain, atau server tak terjangkau) dan perlu dicek lagi.
  Future<bool> run(List<KitchenOrder> orders) async {
    final todo = orders.where(_waiting).toList();
    if (todo.isEmpty) return false;
    if (_busy) return true;
    _busy = true;
    var again = false;
    try {
      // Tanpa printer, jatahnya dibiarkan untuk HP kasir lain.
      if (!await hasPrinter()) return true;
      for (final o in todo) {
        bool granted;
        try {
          granted = await claim(o.pickup!.id);
        } catch (_) {
          granted = false;
        }
        if (!granted) {
          again = true;
          continue;
        }
        _tried.add(o.id);
        onResult(o, await print(o));
      }
    } finally {
      _busy = false;
    }
    return again;
  }
}
