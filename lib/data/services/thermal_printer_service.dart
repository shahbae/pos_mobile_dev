import 'package:esc_pos_utils_plus/esc_pos_utils_plus.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:image/image.dart' as img;
import 'package:intl/intl.dart';
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';

import 'package:pos_mobile/data/models/receipt_model.dart';

/// Service untuk mencetak nota ke printer thermal Bluetooth (ESC/POS).
class ThermalPrinterService {
  static final NumberFormat _money = NumberFormat.decimalPattern('id_ID');
  static final DateFormat _dateFmt = DateFormat('dd/MM/yyyy HH:mm');
  static final DateFormat _timeFmt = DateFormat('HH:mm');

  static const String _logoAsset = 'lib/images/logo_estehcandi.png';

  /// Cache logo yang sudah di-decode & di-resize per lebar kertas (px)
  /// supaya tidak diproses ulang tiap cetak.
  static final Map<int, img.Image?> _logoCache = {};

  /// Muat logo dari asset, ubah ke grayscale, dan resize agar pas dengan lebar
  /// area cetak. Return null bila asset tak ada / gagal decode (nota tetap
  /// tercetak tanpa logo).
  Future<img.Image?> _loadLogo(int maxWidth) async {
    if (_logoCache.containsKey(maxWidth)) return _logoCache[maxWidth];
    img.Image? logo;
    try {
      final data = await rootBundle.load(_logoAsset);
      final decoded = img.decodeImage(data.buffer.asUint8List());
      if (decoded != null) {
        final resized = decoded.width > maxWidth
            ? img.copyResize(decoded, width: maxWidth)
            : decoded;
        logo = img.grayscale(resized);
      }
    } catch (_) {
      logo = null;
    }
    _logoCache[maxWidth] = logo;
    return logo;
  }

  /// Lebar area cetak (px) per ukuran kertas.
  int _printWidth(PaperSize size) => size == PaperSize.mm80 ? 512 : 384;

  /// Ekor nota: ruang sobek + perintah potong (opsional).
  ///
  /// JANGAN pakai `Generator.cut()` di sini. Selain mengirim perintah potong,
  /// method itu diam-diam menyelipkan 5 baris kosong (lihat generator.dart:414
  /// pada esc_pos_utils_plus 2.0.4) sehingga ekornya jadi ~18 mm tanpa terlihat
  /// dari kode pemanggil.
  ///
  /// Perintah potong (GS V) hanya dikirim bila printer memang punya pemotong.
  /// Pada printer tanpa pemotong — mayoritas printer bluetooth mini yang dipakai
  /// kasir — firmware umumnya menafsirkan GS V sebagai "majukan kertas ke posisi
  /// pemotong". Jarak majunya konstanta firmware dan bisa jauh lebih panjang
  /// dari nota itu sendiri, yang muncul sebagai kertas kosong panjang di bawah
  /// nota. Ini penyebab keluhan "cetakan bawahnya panjang banget"; besarnya
  /// berbeda-beda per model, jadi hanya sebagian kasir yang mengalaminya.
  List<int> _tail(Generator g, {required bool hasCutter}) {
    // 2 baris cukup untuk menyisakan ruang sobek di atas tear bar.
    List<int> bytes = g.feed(2);
    if (hasCutter) bytes += g.cut();
    return bytes;
  }

  /// Cek izin Bluetooth (akan meminta izin runtime di Android 12+).
  Future<bool> get permissionGranted => PrintBluetoothThermal.isPermissionBluetoothGranted;

  /// Cek apakah Bluetooth aktif.
  Future<bool> get bluetoothEnabled => PrintBluetoothThermal.bluetoothEnabled;

  /// Daftar perangkat Bluetooth yang sudah dipasangkan (paired).
  Future<List<BluetoothInfo>> getPairedDevices() => PrintBluetoothThermal.pairedBluetooths;

  /// Status koneksi saat ini.
  Future<bool> get isConnected => PrintBluetoothThermal.connectionStatus;

  Future<bool> connect(String mac) => PrintBluetoothThermal.connect(macPrinterAddress: mac);

  Future<bool> get disconnect => PrintBluetoothThermal.disconnect;

  /// Cetak nota ke printer yang sedang terhubung.
  ///
  /// [openDrawer] mengirim perintah kick laci kas (ESC p) di awal cetak.
  /// Hanya berfungsi bila laci dicolok ke port RJ11/RJ12 printer.
  ///
  /// [banner] dicetak besar di atas nota, [bannerLines] di bawahnya — dipakai
  /// nota pesanan Web Pickup ("WEB PICKUP P012", nama, jam ambil; revisi owner
  /// 9 Des W11) supaya tidak tertukar dengan pesanan kasir.
  Future<bool> printReceipt(
    Receipt receipt, {
    PaperSize paperSize = PaperSize.mm58,
    bool openDrawer = false,
    PosDrawer drawerPin = PosDrawer.pin2,
    bool hasCutter = false,
    String? banner,
    List<String> bannerLines = const [],
  }) async {
    final bytes = await _buildBytes(
      receipt,
      paperSize,
      openDrawer: openDrawer,
      drawerPin: drawerPin,
      hasCutter: hasCutter,
      banner: banner,
      bannerLines: bannerLines,
    );
    return PrintBluetoothThermal.writeBytes(bytes);
  }

  /// Kirim perintah buka laci kas saja (tanpa mencetak apa pun).
  ///
  /// Laci harus terhubung ke port cash drawer (RJ11/RJ12) di printer —
  /// printer bluetooth mini/portable umumnya tidak punya port ini.
  Future<bool> openCashDrawer({PosDrawer pin = PosDrawer.pin2}) async {
    final profile = await CapabilityProfile.load();
    final g = Generator(PaperSize.mm58, profile);
    return PrintBluetoothThermal.writeBytes(g.drawer(pin: pin));
  }

  /// Kirim tes cetak singkat untuk verifikasi koneksi printer.
  Future<bool> printTest({
    PaperSize paperSize = PaperSize.mm58,
    bool hasCutter = false,
  }) async {
    final profile = await CapabilityProfile.load();
    final g = Generator(paperSize, profile);
    List<int> bytes = [];
    bytes += g.text('TES CETAK',
        styles: const PosStyles(
            align: PosAlign.center, bold: true, height: PosTextSize.size2, width: PosTextSize.size2));
    bytes += g.hr();
    bytes += g.text('Printer berhasil terhubung', styles: const PosStyles(align: PosAlign.center));
    bytes += g.text(_dateFmt.format(DateTime.now()), styles: const PosStyles(align: PosAlign.center));
    bytes += _tail(g, hasCutter: hasCutter);
    return PrintBluetoothThermal.writeBytes(bytes);
  }

  Future<List<int>> _buildBytes(
    Receipt r,
    PaperSize paperSize, {
    bool openDrawer = false,
    PosDrawer drawerPin = PosDrawer.pin2,
    bool hasCutter = false,
    String? banner,
    List<String> bannerLines = const [],
  }) async {
    final profile = await CapabilityProfile.load();
    final g = Generator(paperSize, profile);
    List<int> bytes = [];

    // Kick laci kas dikirim paling awal agar laci terbuka bersamaan cetak.
    if (openDrawer) bytes += g.drawer(pin: drawerPin);

    // Logo di paling atas (di-center). Dilewati bila gagal dimuat.
    // Ukuran ideal ~55% lebar cetak: tidak terlalu kecil, tak melebihi awal.
    final logo = await _loadLogo((_printWidth(paperSize) * 0.55).round());
    if (logo != null) {
      // Tanpa feed agar nama cabang menempel dekat di bawah logo.
      bytes += g.image(logo, align: PosAlign.center);
    }

    // Header toko
    if (r.store.name.isNotEmpty) {
      bytes += g.text(
        r.store.name,
        styles: const PosStyles(
          align: PosAlign.center,
          bold: true,
        ),
      );
    }
    bytes += g.hr(ch: '=');

    // Penanda pesanan web (W11): besar, di atas segalanya.
    if (banner != null && banner.isNotEmpty) {
      bytes += g.text(
        banner,
        styles: const PosStyles(align: PosAlign.center, bold: true, height: PosTextSize.size2, width: PosTextSize.size2),
      );
      for (final line in bannerLines) {
        if (line.trim().isEmpty) continue;
        bytes += g.text(line, styles: const PosStyles(align: PosAlign.center, bold: true));
      }
      bytes += g.hr(ch: '=');
    }

    // Nomor antrean — dicetak paling atas dan besar, karena inilah satu-satunya
    // angka yang dibaca pelanggan dari jauh saat namanya dipanggil. Dilewati
    // untuk transaksi yang belum punya nomor (QRIS belum lunas, atau nota lama
    // sebelum fitur ini ada).
    if (r.hasQueueNo) {
      bytes += g.text(
        'ANTRIAN',
        styles: const PosStyles(align: PosAlign.center),
      );
      bytes += g.text(
        '${r.queueNo}',
        styles: const PosStyles(
          align: PosAlign.center,
          bold: true,
          height: PosTextSize.size2,
          width: PosTextSize.size2,
        ),
      );
      bytes += g.hr(ch: '=');
    }

    // Estimasi siap — tepat di bawah nomor antrean (revisi 18 Sep 2026): dua
    // hal yang dicari pelanggan sesudah membayar adalah "nomor saya berapa"
    // dan "jadi jam berapa", jadi keduanya berdampingan di atas, bukan
    // estimasinya terselip di bawah rincian bayar.
    //
    // Dicetak sebagai jam absolut — kertas tidak ikut berjalan, jadi hitung
    // mundur tidak berguna. Tanpa estimasi barisnya dilewati.
    if (r.hasEstimate) {
      bytes += g.text(
        'Estimasi siap ${_timeFmt.format(r.estimatedReadyAt!.toLocal())}',
        styles: const PosStyles(align: PosAlign.center, bold: true),
      );
      // "+/-" dan bukan "±": codepage printer (CP437) memetakan ± ke karakter
      // blok, jadi simbolnya tercetak sebagai sampah.
      // "tunggu", bukan "proses": angkanya sudah termasuk antrean pesanan lain
      // di depan, bukan cuma waktu meracik pesanan ini.
      bytes += g.text(
        'Perkiraan tunggu +/-${r.estimatedPrepMinutes} menit',
        styles: const PosStyles(align: PosAlign.center),
      );
      bytes += g.hr(ch: '=');
    }

    // Pesanan jatah: bukan penjualan, jadi ditandai jelas di atas.
    if (r.isAllowance) {
      bytes += g.text('JATAH KARYAWAN', styles: const PosStyles(align: PosAlign.center, bold: true));
      if (r.recipientName != null) {
        bytes += g.text('Untuk ${r.recipientName}', styles: const PosStyles(align: PosAlign.center));
      }
      bytes += g.hr();
    }

    // Info transaksi
    bytes += g.text('No    : ${r.invoiceNo}');
    if (r.createdAt != null) {
      bytes += g.text('Tanggal: ${_dateFmt.format(r.createdAt!.toLocal())}');
    }
    bytes += g.text('Kasir : ${r.cashierName}');
    if (r.customerName != null) {
      bytes += g.text('Plgn  : ${r.customerName}');
    }
    bytes += g.text('Bayar : ${_paymentLabel(r.paymentMethod)}');
    bytes += g.hr();

    // Item
    for (final item in r.items) {
      bytes += g.text(item.displayName, styles: const PosStyles(bold: true));
      bytes += g.row([
        PosColumn(text: '  ${item.qty} x ${_money.format(item.price)}', width: 7),
        PosColumn(
          text: _money.format(item.lineTotal),
          width: 5,
          styles: const PosStyles(align: PosAlign.right),
        ),
      ]);
      // Topping per item
      for (final t in item.toppings) {
        bytes += g.row([
          PosColumn(
            text: '  + ${t.name} x${t.qty}${t.isFree ? ' (gratis)' : ''}',
            width: 8,
          ),
          PosColumn(
            text: t.isFree ? '' : _money.format(t.lineTotal),
            width: 4,
            styles: const PosStyles(align: PosAlign.right),
          ),
        ]);
      }
    }
    bytes += g.hr();

    // Ringkasan
    bytes += _summaryRow(g, 'Subtotal', r.subtotal);
    if (r.promos.isNotEmpty) {
      for (final p in r.promos) {
        bytes += _summaryRow(g, p.name, -p.discount);
      }
    } else if (r.promoDiscount > 0) {
      bytes += _summaryRow(g, 'Diskon Promo', -r.promoDiscount);
    }
    if (r.discount > 0) {
      bytes += _summaryRow(g, 'Diskon', -r.discount);
      if (r.discountReason != null) bytes += g.text('  (${r.discountReason})');
    }
    if (r.tax > 0) bytes += _summaryRow(g, 'Pajak', r.tax);
    bytes += g.hr();
    // TOTAL ditonjolkan (teks lebih besar)
    bytes += g.row([
      PosColumn(
        text: 'TOTAL',
        width: 6,
        styles: const PosStyles(bold: true, height: PosTextSize.size2),
      ),
      PosColumn(
        text: _money.format(r.total),
        width: 6,
        styles: const PosStyles(align: PosAlign.right, bold: true, height: PosTextSize.size2),
      ),
    ]);
    bytes += g.hr(ch: '=');

    if (r.isAllowance) {
      bytes += g.text('Tidak dibayar - memakai jatah', styles: const PosStyles(align: PosAlign.center));
    } else {
      bytes += _summaryRow(g, _paymentLabel(r.paymentMethod), r.paid);
      bytes += _summaryRow(g, 'Kembalian', r.change);
    }
    if (r.paymentRef != null && r.paymentRef!.isNotEmpty) {
      bytes += g.text('Ref: ${r.paymentRef}');
    }


    // Footer
    bytes += g.feed(1);
    final footer = r.store.footerNote.isNotEmpty
        ? r.store.footerNote
        : 'Terima kasih atas kunjungan Anda';
    bytes += g.text(footer, styles: const PosStyles(align: PosAlign.center, bold: true));
    if (r.store.complaintNote.isNotEmpty) {
      bytes += g.text(r.store.complaintNote,
          styles: const PosStyles(align: PosAlign.center));
    }
    bytes += _tail(g, hasCutter: hasCutter);

    return bytes;
  }

  List<int> _summaryRow(Generator g, String label, num value, {bool bold = false}) {
    final style = PosStyles(bold: bold);
    return g.row([
      PosColumn(text: label, width: 7, styles: style),
      PosColumn(
        text: _money.format(value),
        width: 5,
        styles: PosStyles(align: PosAlign.right, bold: bold),
      ),
    ]);
  }

  static String _paymentLabel(String method) {
    switch (method.toLowerCase()) {
      case 'cash':
        return 'Tunai';
      case 'transfer':
      case 'bank_transfer':
        return 'Transfer';
      case 'qris':
        return 'QRIS';
      case 'debit':
        return 'Debit';
      case 'credit':
        return 'Kredit';
      case 'ewallet':
        return 'E-Wallet';
      case 'allowance':
        return 'Jatah';
      default:
        return method.isEmpty ? 'Bayar' : method.toUpperCase();
    }
  }
}
