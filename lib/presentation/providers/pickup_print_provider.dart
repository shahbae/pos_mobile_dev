import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/repositories/receipt_repository.dart';
import 'package:pos_mobile/data/services/printer_prefs.dart';
import 'package:pos_mobile/presentation/providers/printer_provider.dart';

/// Pesanan web yang notanya gagal tercetak saat Siap (kartu menampilkan
/// "Cetak ulang"). Revisi owner 9 Des, W11.
final pickupPrintFailedProvider = StateProvider<Set<int>>((ref) => const {});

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

/// Cetak nota pesanan web ke printer yang dipilih di Pengaturan. Mengembalikan
/// null bila tercetak, selain itu kalimat untuk kasir. Siap tetap tersimpan
/// apa pun hasilnya; yang gagal ditandai supaya kartu menawarkan Cetak ulang.
Future<String?> printWebPickupReceipt(Ref ref, KitchenOrder order) async {
  final failed = ref.read(pickupPrintFailedProvider.notifier);
  void mark(bool bad) {
    final next = {...failed.state};
    bad ? next.add(order.id) : next.remove(order.id);
    failed.state = next;
  }

  final mac = await PrinterPrefs.getMac();
  if (mac == null || mac.isEmpty) {
    mark(true);
    return 'Printer belum dipilih. Atur di Pengaturan > Printer, lalu tekan Cetak ulang.';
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
    mark(!ok);
    return ok ? null : 'Nota ${webPickupBanner(order)} gagal dicetak. Periksa printer, lalu tekan Cetak ulang.';
  } catch (e) {
    mark(true);
    return 'Nota ${webPickupBanner(order)} gagal dicetak: $e';
  }
}

/// Pemicu dari layar (WidgetRef) — membungkus [printWebPickupReceipt].
final webPickupPrinterProvider = Provider<Future<String?> Function(KitchenOrder)>((ref) {
  return (order) => printWebPickupReceipt(ref, order);
});
