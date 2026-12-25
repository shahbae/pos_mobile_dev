/// Model layar monitoring pesanan (KDS).
///
/// Bentuk JSON di sini HARUS sama persis dengan `services.KitchenOrder` di BE
/// (`internal/services/kitchen_service.go`) — payload frame SSE dan response
/// snapshot `GET /kds/orders` memakai struct yang sama, jadi parser ini dipakai
/// untuk keduanya. Kalau salah satu berubah, keduanya ikut berubah.

/// Status dapur. Alur: queued → preparing → ready → served.
/// `served` membuat kartu hilang dari layar.
const kitchenStatusQueued = 'queued';
const kitchenStatusPreparing = 'preparing';
const kitchenStatusReady = 'ready';
const kitchenStatusServed = 'served';

/// Status kelima, **hanya dibuat sistem** saat kasir menutup shift: semua
/// pesanan yang masih di layar disapu ke sini supaya shift berikutnya mulai
/// bersih (docs/api-prep-time-dan-reset-kds-fe.md §2). PATCH status menolaknya
/// dengan 400 — jangan pernah dikirim dari sini. Di layar diperlakukan sama
/// seperti `served`: kartunya dihapus.
const kitchenStatusClosed = 'closed';

/// "Ditinggal" (revisi owner 21 Nov 2026): pelanggan pergi sebelum mengambil.
/// Kasir mengeluarkannya dari pita antrean; pesanan tetap bisa dibuka dan
/// Diserahkan bila pelanggannya kembali. Tutup shift menyapunya ke `closed`.
const kitchenStatusSkipped = 'skipped';

/// "Terjadwal" (Web Pickup, Tahap 8): pesanan web yang sudah lunas tetapi jam
/// ambilnya masih jauh. **Hanya dibuat server**; naik sendiri ke `queued` pada
/// jam ambil − waktu buat − jeda, lalu datang sebagai `order.paid`. Snapshot
/// hanya memuatnya bila diminta, dan tidak ada tombol yang menyetelnya.
const kitchenStatusScheduled = 'scheduled';

/// Asal pesanan di kartu (`source`): `online`/`offline` = kasir,
/// `web_pickup` = dipesan pelanggan dari web.
const kitchenSourceWebPickup = 'web_pickup';

/// Status yang membuat kartu hilang dari layar.
bool isKitchenTerminalStatus(String status) =>
    status == kitchenStatusServed || status == kitchenStatusClosed;

/// Status yang masih tampil di layar (dipakai sebagai filter snapshot).
const kitchenActiveStatuses = [
  kitchenStatusQueued,
  kitchenStatusPreparing,
  kitchenStatusReady,
];

/// Status berikutnya dalam alur, atau null bila sudah di ujung.
String? nextKitchenStatus(String status) {
  switch (status) {
    case kitchenStatusQueued:
      return kitchenStatusPreparing;
    case kitchenStatusPreparing:
      return kitchenStatusReady;
    case kitchenStatusReady:
      return kitchenStatusServed;
    default:
      return null;
  }
}

/// Tampilan monitoring menurut tugas (revisi owner 5 Nov), searah dengan KPI:
/// "Mulai Buat" dan "Siap" dinilai di KPI penyaji (C4.1), "Diserahkan" di KPI
/// kasir (C3.3).
enum KitchenView { server, cashier }

String kitchenViewLabel(KitchenView view) =>
    view == KitchenView.server ? 'Penyaji' : 'Kasir';

/// Tombol di tampilan ini hanya untuk status yang menjadi tugasnya.
bool kitchenViewCanAdvance(KitchenView view, String status) =>
    view == KitchenView.server
        ? status == kitchenStatusQueued || status == kitchenStatusPreparing
        : status == kitchenStatusReady;

/// Penyaji hanya melihat yang masih harus dibuat. Kasir melihat semuanya supaya
/// bisa menjawab pelanggan, dengan yang siap diserahkan di depan. Di dalam tiap
/// kelompok urutan [orders] dipertahankan.
List<KitchenOrder> kitchenOrdersForView(List<KitchenOrder> orders, KitchenView view) {
  if (view == KitchenView.server) {
    return [
      for (final o in orders)
        if (kitchenViewCanAdvance(view, o.status)) o,
    ];
  }
  return [
    for (final o in orders)
      if (o.status == kitchenStatusReady) o,
    for (final o in orders)
      if (o.status != kitchenStatusReady) o,
  ];
}

/// Jumlah pesanan yang menunggu tombol di tampilan ini.
int kitchenViewPending(List<KitchenOrder> orders, KitchenView view) =>
    orders.where((o) => kitchenViewCanAdvance(view, o.status)).length;

/// Label tombol aksi yang memindahkan pesanan ke status berikutnya.
String? kitchenActionLabel(String status) {
  switch (status) {
    case kitchenStatusQueued:
      return 'Mulai Buat';
    case kitchenStatusPreparing:
      return 'Siap';
    case kitchenStatusReady:
      return 'Diserahkan';
    default:
      return null;
  }
}

/// Label status untuk badge di kartu.
String kitchenStatusLabel(String status) {
  switch (status) {
    case kitchenStatusQueued:
      return 'Antre';
    case kitchenStatusPreparing:
      return 'Dibuat';
    case kitchenStatusReady:
      return 'Siap';
    case kitchenStatusServed:
      return 'Selesai';
    case kitchenStatusClosed:
      return 'Tutup Shift';
    case kitchenStatusSkipped:
      return 'Ditinggal';
    case kitchenStatusScheduled:
      return 'Terjadwal';
    default:
      return status;
  }
}

/// Satu kantong atau sedotan yang sudah disimpan kasir untuk pesanan web.
class PickupPackagingItem {
  final int id;
  final String name;
  final int qty;

  const PickupPackagingItem({required this.id, required this.name, required this.qty});
}

/// Kantong & sedotan yang sudah disimpan kasir ("Simpan dulu", 25 Des) sebelum
/// pelanggannya datang. Daftar kosong = dipilih tanpa kantong/sedotan.
class PickupPackaging {
  final List<PickupPackagingItem> plastics;
  final List<PickupPackagingItem> sedotans;

  const PickupPackaging({this.plastics = const [], this.sedotans = const []});

  factory PickupPackaging.fromJson(Map<String, dynamic> json) {
    List<PickupPackagingItem> read(String key) => [
      for (final e in (json[key] as List? ?? const []).whereType<Map>())
        PickupPackagingItem(id: _toInt(e['id']) ?? 0, name: e['name']?.toString() ?? '-', qty: _toInt(e['qty']) ?? 0),
    ];
    return PickupPackaging(plastics: read('plastics'), sedotans: read('sedotans'));
  }

  Map<int, int> get plasticQty => {for (final p in plastics) p.id: p.qty};
  Map<int, int> get sedotanQty => {for (final s in sedotans) s.id: s.qty};

  /// "Plastik 1cup ×1 · Sedotan kecil ×1" untuk kartu.
  String get label {
    final all = [...plastics, ...sedotans];
    return all.isEmpty ? 'Tanpa plastik & sedotan' : all.map((e) => '${e.name} ×${e.qty}').join(' · ');
  }
}

/// Bagian Web Pickup sebuah kartu (`pickup` di JSON): nomor P yang disebut
/// pelanggan, jam ambil, dan id pesanan web untuk tombol Selesai / Tidak
/// diambil / Tidak bisa dibuat (`/pickup-orders/:id/…`).
class KitchenPickup {
  final int id;
  final String orderNo;
  final DateTime? pickupAt;
  final String customerName;

  /// Notanya sudah tercetak di salah satu HP kasir (PU13).
  final bool printed;

  /// Kantong & sedotan yang sudah disimpan. Null = belum dipilih.
  final PickupPackaging? packaging;

  const KitchenPickup({
    required this.id,
    this.orderNo = '',
    this.pickupAt,
    this.customerName = '',
    this.printed = false,
    this.packaging,
  });

  factory KitchenPickup.fromJson(Map<String, dynamic> json) {
    final raw = json['pickup_at']?.toString();
    return KitchenPickup(
      id: _toInt(json['id']) ?? 0,
      orderNo: json['order_no']?.toString() ?? '',
      pickupAt: (raw == null || raw.isEmpty) ? null : DateTime.tryParse(raw)?.toLocal(),
      customerName: json['customer_name']?.toString() ?? '',
      printed: json['printed'] == true,
      packaging: json['packaging'] is Map ? PickupPackaging.fromJson(Map<String, dynamic>.from(json['packaging'] as Map)) : null,
    );
  }

  KitchenPickup withPackaging(PickupPackaging packaging) => KitchenPickup(
    id: id,
    orderNo: orderNo,
    pickupAt: pickupAt,
    customerName: customerName,
    printed: printed,
    packaging: packaging,
  );

  /// Tag notifikasi push pesanan ini (`pickup.new` lalu `pickup.release`
  /// memakai tag yang sama), untuk menghentikan alarm "Buat sekarang".
  String get pushTag => 'pickup-$id';
}

/// Sedotan otomatis untuk pesanan web, dengan aturan yang sama dengan checkout
/// kasir: `with_topping` = gelas bertopping, `without_topping` = sisanya.
int pickupSedotanAutoQty(KitchenOrder order, String autoFor) {
  switch (autoFor) {
    case 'with_topping':
      return order.items.where((i) => i.toppings.isNotEmpty).fold(0, (s, i) => s + i.qty);
    case 'without_topping':
      return order.items.where((i) => i.toppings.isEmpty).fold(0, (s, i) => s + i.qty);
    default:
      return 0;
  }
}

/// Jam "12.49" untuk label kartu.
String kitchenClock(DateTime t) => '${t.hour.toString().padLeft(2, '0')}.${t.minute.toString().padLeft(2, '0')}';

/// Satu baris item pada kartu dapur.
class KitchenOrderItem {
  final int id;
  final String name;

  /// Nama varian (mis. "Large"). Kosong bila produk tanpa varian.
  final String variantName;
  final int qty;

  /// Topping sudah dirakit BE jadi label siap tampil, mis. "Boba x2".
  final List<String> toppings;

  const KitchenOrderItem({
    required this.id,
    required this.name,
    this.variantName = '',
    required this.qty,
    this.toppings = const [],
  });

  factory KitchenOrderItem.fromJson(Map<String, dynamic> json) {
    return KitchenOrderItem(
      id: _toInt(json['id']) ?? 0,
      name: json['name']?.toString() ?? '-',
      variantName: json['variant_name']?.toString() ?? '',
      qty: _toInt(json['qty']) ?? 0,
      toppings: (json['toppings'] as List?)
              ?.map((e) => e.toString())
              .toList(growable: false) ??
          const [],
    );
  }

  /// Nama lengkap termasuk varian, mis. "Es Teh Candi (Large)".
  String get displayName =>
      variantName.isEmpty ? name : '$name ($variantName)';
}

/// Satu pesanan terbayar yang sedang dikerjakan dapur.
class KitchenOrder {
  final int id;
  final int branchId;

  /// Nomor invoice. Bisa kosong untuk transaksi QRIS yang belum settle —
  /// tapi pesanan yang sampai ke layar ini selalu sudah lunas, jadi praktis
  /// selalu terisi.
  final String invoiceNo;

  /// Nama pelanggan (atas nama). Kosong bila kasir tidak mengisi.
  final String customerName;
  final String status;
  final String paymentMethod;
  final List<KitchenOrderItem> items;

  /// Waktu pembayaran dikonfirmasi. Null untuk transaksi lama (sebelum fitur
  /// ini ada) — dianggap tanpa timer.
  final DateTime? paidAt;
  final String cashierName;

  /// Estimasi waktu pembuatan (menit, sudah dibulatkan ke kelipatan 5) —
  /// nilainya sama persis dengan yang tercetak di nota pelanggan. `0` =
  /// produknya belum diisi waktu pembuatan, bukan berarti instan.
  final int prepMinutes;

  /// Nomor antrean yang dipanggil — sama dengan yang tercetak di nota.
  final int queueNo;

  /// Janji siap yang dibekukan saat pembayaran. Null = tidak ada estimasi →
  /// jangan tampilkan penanda telat sama sekali.
  final DateTime? estimatedReadyAt;

  /// `online` / `offline` / `web_pickup`. Kosong dari server lama.
  final String source;

  /// Terisi untuk pesanan Web Pickup.
  final KitchenPickup? pickup;

  /// Pesanan jatah (revisi 13 Des): nama penerimanya (K9), yang bisa berbeda
  /// dari kasir yang memasukkan, dan jumlah kantong plastik yang dipakai (K10).
  /// Kosong/0 untuk penjualan biasa dan dari server lama.
  final String recipientName;
  final int bagQty;

  const KitchenOrder({
    required this.id,
    required this.branchId,
    this.invoiceNo = '',
    this.customerName = '',
    required this.status,
    this.paymentMethod = '',
    this.items = const [],
    this.paidAt,
    this.cashierName = '',
    this.prepMinutes = 0,
    this.queueNo = 0,
    this.estimatedReadyAt,
    this.source = '',
    this.pickup,
    this.recipientName = '',
    this.bagQty = 0,
  });

  factory KitchenOrder.fromJson(Map<String, dynamic> json) {
    final rawPaidAt = json['paid_at']?.toString();
    final rawReadyAt = json['estimated_ready_at']?.toString();
    return KitchenOrder(
      id: _toInt(json['id']) ?? 0,
      branchId: _toInt(json['branch_id']) ?? 0,
      invoiceNo: json['invoice_no']?.toString() ?? '',
      customerName: json['customer_name']?.toString() ?? '',
      status: json['status']?.toString() ?? kitchenStatusQueued,
      paymentMethod: json['payment_method']?.toString() ?? '',
      items: (json['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => KitchenOrderItem.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      paidAt: (rawPaidAt == null || rawPaidAt.isEmpty)
          ? null
          : DateTime.tryParse(rawPaidAt)?.toLocal(),
      cashierName: json['cashier_name']?.toString() ?? '',
      prepMinutes: _toInt(json['prep_minutes']) ?? 0,
      queueNo: _toInt(json['queue_no']) ?? 0,
      estimatedReadyAt: (rawReadyAt == null || rawReadyAt.isEmpty)
          ? null
          : DateTime.tryParse(rawReadyAt)?.toLocal(),
      source: json['source']?.toString() ?? '',
      pickup: json['pickup'] is Map ? KitchenPickup.fromJson(Map<String, dynamic>.from(json['pickup'] as Map)) : null,
      recipientName: json['recipient_name']?.toString() ?? '',
      bagQty: _toInt(json['bag_qty']) ?? 0,
    );
  }

  KitchenOrder copyWith({String? status, KitchenPickup? pickup}) {
    return KitchenOrder(
      id: id,
      branchId: branchId,
      invoiceNo: invoiceNo,
      customerName: customerName,
      status: status ?? this.status,
      paymentMethod: paymentMethod,
      items: items,
      paidAt: paidAt,
      cashierName: cashierName,
      prepMinutes: prepMinutes,
      queueNo: queueNo,
      estimatedReadyAt: estimatedReadyAt,
      source: source,
      pickup: pickup ?? this.pickup,
      recipientName: recipientName,
      bagQty: bagQty,
    );
  }

  /// Pesanan jatah karyawan (dibayar dari saldo jatah).
  bool get isAllowance => paymentMethod == 'allowance';

  /// Nama penerima jatah, kata pertama saja: untuk chip pita yang sempit.
  String get recipientShort => recipientName.trim().split(RegExp(r'\s+')).first;

  /// Penanda kantong plastik hanya untuk pesanan jatah (K10).
  bool get allowanceWithBag => isAllowance && bagQty > 0;

  /// Label metode bayar di kaki kartu Monitoring: "JATAH" menggantikan
  /// "ALLOWANCE" (nama penerimanya ditulis di kepala kartu, [recipientLine]).
  String get paymentLabel => isAllowance ? 'JATAH' : paymentMethod.toUpperCase();

  /// Baris nama di kepala kartu dan lembar rincian: "Jatah Diyan Saputra".
  /// Kosong bila bukan jatah atau server lama tidak mengirim namanya.
  String get recipientLine => isAllowance && recipientName.isNotEmpty ? 'Jatah $recipientName' : '';

  /// Teks penanda kantong: "Pakai kantong plastik" atau "… (2)".
  String get bagLabel => bagQty > 1 ? 'Pakai kantong plastik ($bagQty)' : 'Pakai kantong plastik';

  /// Pesanan dari web pelanggan (Tahap 8).
  bool get isWebPickup => pickup != null || source == kitchenSourceWebPickup;

  /// Pesanan web yang notanya menunggu dicetak kasir: Siap dan belum tercetak
  /// di HP mana pun (PU13).
  bool get needsPickupPrint => pickup != null && status == kitchenStatusReady && !pickup!.printed;

  /// Nama pemesan: dari transaksi, atau dari pesanan web.
  String get displayCustomer => customerName.isNotEmpty ? customerName : (pickup?.customerName ?? '');

  /// Tidak diambil baru boleh ditandai sesudah jam ambil lewat (server
  /// menolak lebih awal dengan `not_due`).
  bool noShowDue(DateTime now) {
    final at = pickup?.pickupAt;
    return at != null && !now.isBefore(at);
  }

  /// Sudah berapa lama pesanan ini menunggu sejak dibayar.
  Duration get waiting =>
      paidAt == null ? Duration.zero : DateTime.now().difference(paidAt!);

  /// Ada janji siap yang bisa ditampilkan/dinilai.
  bool get hasEstimate => estimatedReadyAt != null;

  /// Sudah lewat janji siap. Tanpa estimasi selalu `false` — bukan berarti
  /// tepat waktu, tapi memang tidak ada yang bisa dinilai.
  bool get isLate =>
      estimatedReadyAt != null && DateTime.now().isAfter(estimatedReadyAt!);

  /// Selisih terhadap janji siap: positif = telat sekian, negatif = sisa waktu.
  Duration get lateness => estimatedReadyAt == null
      ? Duration.zero
      : DateTime.now().difference(estimatedReadyAt!);

  /// Total item (bukan jumlah baris) — dipakai di header kartu.
  int get totalQty => items.fold(0, (sum, i) => sum + i.qty);

  /// Judul kartu: nomor invoice, atau nomor transaksi bila invoice kosong.
  /// Judul kartu. Nomor antrean didahulukan karena itulah angka yang
  /// dipanggil ke pelanggan dan yang tercetak besar di notanya — dapur dan
  /// kasir jadi menyebut angka yang sama. Nomor nota dipakai sebagai cadangan
  /// untuk pesanan lama yang belum punya nomor antrean.
  String get displayNumber {
    // Pesanan web dipanggil dengan nomor P-nya, bukan nomor antrean.
    final p = pickup?.orderNo ?? '';
    if (p.isNotEmpty) return p;
    if (queueNo > 0) return 'Antrian $queueNo';
    return invoiceNo.isNotEmpty ? invoiceNo : '#$id';
  }

  /// Label pendek untuk pita antrean: "#12", atau nomor invoice terakhir.
  String get shortNumber {
    final p = pickup?.orderNo ?? '';
    if (p.isNotEmpty) return p;
    if (queueNo > 0) return '#$queueNo';
    if (invoiceNo.length > 4) return '#${invoiceNo.substring(invoiceNo.length - 4)}';
    return invoiceNo.isNotEmpty ? invoiceNo : '#$id';
  }
}

int? _toInt(dynamic v) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}
