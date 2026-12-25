import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/repositories/kitchen_repository.dart';
import 'package:pos_mobile/data/services/push_service.dart';
import 'package:pos_mobile/data/services/sse_client.dart';
import 'package:pos_mobile/presentation/providers/attendance_provider.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';

/// Nama event SSE — kontrak bersama dengan `internal/realtime/hub.go`.
/// Mengubah salah satunya = breaking change di kedua sisi.
const _eventOrderPaid = 'order.paid';
const _eventOrderStatusChanged = 'order.status_changed';
const _eventOrderVoided = 'order.voided';

/// Serah tugas izin keluar dimulai atau berakhir di cabang ini (no. 106).
const _eventDutyChanged = 'duty.changed';

class KitchenDisplayState {
  final List<KitchenOrder> orders;

  /// Pesanan Ditinggal (revisi owner 21 Nov 2026), terpisah dari [orders].
  final List<KitchenOrder> skipped;

  /// Pesanan web Terjadwal (Tahap 8): sudah lunas, belum waktunya dibuat.
  /// Diurutkan menurut jam ambil.
  final List<KitchenOrder> scheduled;

  /// Stream SSE sedang tersambung.
  final bool connected;

  /// Snapshot pertama belum selesai dimuat.
  final bool loading;

  /// Error terakhir yang perlu ditampilkan sekali (snackbar / banner).
  final String? error;

  const KitchenDisplayState({
    this.orders = const [],
    this.skipped = const [],
    this.scheduled = const [],
    this.connected = false,
    this.loading = true,
    this.error,
  });

  KitchenDisplayState copyWith({
    List<KitchenOrder>? orders,
    List<KitchenOrder>? skipped,
    List<KitchenOrder>? scheduled,
    bool? connected,
    bool? loading,
    String? error,
    bool clearError = false,
  }) {
    return KitchenDisplayState(
      orders: orders ?? this.orders,
      skipped: skipped ?? this.skipped,
      scheduled: scheduled ?? this.scheduled,
      connected: connected ?? this.connected,
      loading: loading ?? this.loading,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

class KitchenDisplayNotifier extends StateNotifier<KitchenDisplayState> {
  KitchenDisplayNotifier(this._repo, this._branchId, {void Function(String tag)? silenceAlarm, void Function()? onDutyChanged})
      : _silence = silenceAlarm ?? _noSilence,
        _onDutyChanged = onDutyChanged ?? _noop,
        super(const KitchenDisplayState());

  final KitchenRepository _repo;
  final int? _branchId;

  /// Menghentikan notifikasi/alarm push bertag itu (Web Pickup "Buat
  /// sekarang"). Bawaan tidak melakukan apa-apa, supaya tes tidak menyentuh
  /// plugin notifikasi.
  final void Function(String tag) _silence;
  static void _noSilence(String _) {}

  /// Membaca ulang tugas hari ini: dipanggil saat server mengabarkan serah
  /// tugas, saat layar dibuka, tiap notifikasi masuk, dan berkala, supaya
  /// Monitoring berpindah walau salah satu jalur kabarnya gagal.
  final void Function() _onDutyChanged;
  static void _noop() {}

  SseClient? _sse;
  StreamSubscription<SseEvent>? _eventSub;
  bool _disposed = false;

  /// Nomor panggilan [start] terakhir. Pita, layar Monitoring, dan pengawas
  /// cetak bisa memanggilnya bersamaan (mis. saat app kembali dibuka); hanya
  /// yang terakhir yang membuka stream, supaya tidak ada koneksi tertinggal.
  int _run = 0;

  /// Pesanan web Terjadwal tidak dikirim lewat SSE saat lunas (baru saat naik
  /// antrean), jadi daftarnya disegarkan dari snapshot: tiap notifikasi masuk
  /// saat app terbuka (`pickup.new`), dan berkala sebagai cadangan bila push
  /// tidak sampai.
  Timer? _resync;
  static const _resyncEvery = Duration(minutes: 2);
  void _onPush() => _resyncAll();

  void _resyncAll() {
    if (_disposed) return;
    _onDutyChanged();
    unawaited(_loadSnapshot());
  }

  /// Tarik snapshot lalu sambungkan stream. Aman dipanggil berulang —
  /// koneksi lama ditutup dulu (dipakai juga saat app kembali dari background).
  Future<void> start() async {
    if (_disposed) return;
    final run = ++_run;
    await _teardown();
    if (_disposed || run != _run) return;

    _onDutyChanged();
    await _loadSnapshot();
    if (_disposed || run != _run) return;

    final sse = _repo.openStream(
      branchId: _branchId,
      onStateChanged: (isConnected) {
        if (_disposed) return;
        state = state.copyWith(connected: isConnected);
        // Wajib resync tiap kali koneksi pulih: frame yang lewat saat offline
        // tidak dikirim ulang oleh BE.
        if (isConnected) unawaited(_loadSnapshot());
      },
      // 401 pada stream tidak bisa di-retry interceptor (lihat SseClient).
      // Satu request biasa cukup untuk memicu refresh token sebelum reconnect.
      onUnauthorized: _loadSnapshot,
    );
    _sse = sse;
    _eventSub = sse.events.listen(_onEvent);
    _resync = Timer.periodic(_resyncEvery, (_) => _resyncAll());
    PushService.received.addListener(_onPush);
    await sse.connect();
  }

  /// Muat ulang manual (pull-to-refresh / tombol).
  Future<void> refresh() => _loadSnapshot();

  Future<void> _loadSnapshot() async {
    try {
      final orders = await _repo.listActive(branchId: _branchId, withSkipped: true, withScheduled: true);
      if (_disposed) return;
      state = state.copyWith(
        orders: _sorted([
          for (final o in orders)
            if (o.status != kitchenStatusSkipped && o.status != kitchenStatusScheduled) o,
        ]),
        skipped: _sorted([for (final o in orders) if (o.status == kitchenStatusSkipped) o]),
        scheduled: _byPickupTime([for (final o in orders) if (o.status == kitchenStatusScheduled) o]),
        loading: false,
        clearError: true,
      );
    } catch (e) {
      if (_disposed) return;
      debugPrint('[KDS] snapshot gagal: $e');
      state = state.copyWith(loading: false, error: e.toString());
    }
  }

  /// Pintu tes untuk event SSE tanpa membuka stream.
  @visibleForTesting
  void handleEventForTest(SseEvent event) => _onEvent(event);

  void _onEvent(SseEvent event) {
    if (_disposed) return;
    if (event.name == _eventDutyChanged) {
      _onDutyChanged();
      return;
    }

    final KitchenOrder order;
    try {
      order = KitchenOrder.fromJson(
        jsonDecode(event.data) as Map<String, dynamic>,
      );
    } catch (e) {
      debugPrint('[KDS] payload tidak valid (${event.name}): $e');
      return;
    }

    final next = [...state.orders];
    final skipped = [...state.skipped];
    final scheduled = [...state.scheduled];
    void removeEverywhere() {
      next.removeWhere((o) => o.id == order.id);
      skipped.removeWhere((o) => o.id == order.id);
      scheduled.removeWhere((o) => o.id == order.id);
    }

    switch (event.name) {
      case _eventOrderPaid:
        // Pesanan web Terjadwal yang naik antrean juga datang sebagai
        // order.paid: pindah dari Terjadwal ke antrean.
        scheduled.removeWhere((o) => o.id == order.id);
        if (order.status == kitchenStatusScheduled) {
          _upsert(scheduled, order);
        } else {
          _upsert(next, order);
        }
        break;
      case _eventOrderStatusChanged:
        // `closed` datang saat kasir menutup shift (penyapuan sistem) atau
        // pesanan web Tidak diambil — perlakukan sama seperti `served`:
        // kartunya hilang. `skipped` (Ditinggal) pindah ke daftar terpisah.
        removeEverywhere();
        if (order.status == kitchenStatusSkipped) {
          skipped.add(order);
        } else if (order.status == kitchenStatusScheduled) {
          scheduled.add(order);
        } else if (!isKitchenTerminalStatus(order.status)) {
          next.add(order);
        }
        break;
      case _eventOrderVoided:
        // Termasuk pesanan web yang ditandai Tidak bisa dibuat.
        removeEverywhere();
        break;
      default:
        return; // event tak dikenal — abaikan, snapshot tetap benar
    }

    state = state.copyWith(orders: _sorted(next), skipped: _sorted(skipped), scheduled: _byPickupTime(scheduled));
  }

  /// Pindahkan pesanan ke status berikutnya. Optimistic: layar berubah dulu,
  /// event SSE yang mengonfirmasi. Kalau request gagal, dikembalikan.
  /// true bila server menerima perubahannya.
  Future<bool> advance(KitchenOrder order) async {
    final target = nextKitchenStatus(order.status);
    if (target == null) return false;
    return setStatus(order, target);
  }

  /// true bila server menerima perubahannya (dipakai cetak otomatis nota web
  /// saat Siap, W11).
  Future<bool> setStatus(KitchenOrder order, String status) async {
    // `closed` hanya lahir dari tutup shift; BE menolaknya dengan 400.
    if (status == kitchenStatusClosed) return false;

    final before = state.orders;
    final beforeSkipped = state.skipped;

    final optimistic = [for (final o in before) if (o.id != order.id) o];
    final skipped = [for (final o in beforeSkipped) if (o.id != order.id) o];
    if (status == kitchenStatusSkipped) {
      skipped.add(order.copyWith(status: status));
    } else if (status != kitchenStatusServed) {
      optimistic.add(order.copyWith(status: status));
    }
    state = state.copyWith(orders: _sorted(optimistic), skipped: _sorted(skipped), clearError: true);
    // Pesanan web yang mulai dikerjakan tidak perlu dibunyikan lagi.
    if (order.pickup != null) _silence(order.pickup!.pushTag);

    try {
      await _repo.updateStatus(order.id, status);
      return true;
    } catch (e) {
      if (_disposed) return false;
      state = state.copyWith(orders: before, skipped: beforeSkipped, error: e.toString());
      return false;
    }
  }

  /// Web Pickup — Selesai: pelanggan mengambil, dengan kantong dan sedotan
  /// yang dipilih. Mengembalikan pesan galat (mis. stok kantong kurang) untuk
  /// ditampilkan di lembar Selesai, atau null bila berhasil.
  Future<String?> completePickup(KitchenOrder order, {Map<int, int> plastics = const {}, Map<int, int> sedotans = const {}}) =>
      _pickupAction(order, () => _repo.completePickup(order.pickup!.id, plastics: plastics, sedotans: sedotans));

  /// Web Pickup — Simpan dulu: kantong dan sedotan dicatat saat minumannya
  /// dibungkus, pesanannya tetap Siap di layar. Mengembalikan pesan galat
  /// (mis. stok kantong kurang), atau null bila tersimpan.
  Future<String?> savePickupPackaging(KitchenOrder order, {Map<int, int> plastics = const {}, Map<int, int> sedotans = const {}}) async {
    if (order.pickup == null) return 'Bukan pesanan web';
    try {
      final saved = await _repo.savePickupPackaging(order.pickup!.id, plastics: plastics, sedotans: sedotans);
      if (_disposed) return null;
      state = state.copyWith(
        orders: [for (final o in state.orders) o.id == order.id && o.pickup != null ? o.copyWith(pickup: o.pickup!.withPackaging(saved)) : o],
        clearError: true,
      );
      return null;
    } catch (e) {
      return e.toString();
    }
  }

  /// Web Pickup — Tidak diambil (sesudah jam ambil lewat).
  Future<String?> markPickupNoShow(KitchenOrder order) =>
      _pickupAction(order, () => _repo.markPickupNoShow(order.pickup!.id));

  /// Web Pickup — Tidak bisa dibuat.
  Future<String?> markPickupFailed(KitchenOrder order, String reason) =>
      _pickupAction(order, () => _repo.markPickupFailed(order.pickup!.id, reason));

  /// Tombol Web Pickup: kartu langsung keluar dari layar (dari daftar mana pun),
  /// dikembalikan bila server menolak.
  Future<String?> _pickupAction(KitchenOrder order, Future<void> Function() call) async {
    if (order.pickup == null) return 'Bukan pesanan web';
    final before = state;
    state = state.copyWith(
      orders: [for (final o in state.orders) if (o.id != order.id) o],
      skipped: [for (final o in state.skipped) if (o.id != order.id) o],
      scheduled: [for (final o in state.scheduled) if (o.id != order.id) o],
      clearError: true,
    );
    _silence(order.pickup!.pushTag);
    try {
      await call();
      return null;
    } catch (e) {
      if (!_disposed) state = before.copyWith(clearError: true);
      return e.toString();
    }
  }

  /// Hentikan alarm "Buat sekarang" untuk pesanan web yang sudah tampil di
  /// layar ini (dipanggil saat Monitoring dibuka).
  void silenceVisibleWebAlarms() {
    for (final o in [...state.orders, ...state.scheduled]) {
      if (o.pickup != null) _silence(o.pickup!.pushTag);
    }
  }

  void clearError() {
    if (_disposed) return;
    state = state.copyWith(clearError: true);
  }

  void _upsert(List<KitchenOrder> list, KitchenOrder order) {
    final i = list.indexWhere((o) => o.id == order.id);
    if (i >= 0) {
      list[i] = order;
    } else {
      list.add(order);
    }
  }

  /// Terjadwal: jam ambil paling dekat di depan.
  List<KitchenOrder> _byPickupTime(List<KitchenOrder> list) {
    final out = [...list];
    final far = DateTime(9999);
    out.sort((a, b) => (a.pickup?.pickupAt ?? far).compareTo(b.pickup?.pickupAt ?? far));
    return out;
  }

  /// Terlama di depan. Pesanan tanpa `paid_at` (data lama) ditaruh paling akhir.
  List<KitchenOrder> _sorted(List<KitchenOrder> list) {
    final out = [...list];
    out.sort((a, b) {
      final ap = a.paidAt;
      final bp = b.paidAt;
      if (ap == null && bp == null) return a.id.compareTo(b.id);
      if (ap == null) return 1;
      if (bp == null) return -1;
      return ap.compareTo(bp);
    });
    return out;
  }

  Future<void> _teardown() async {
    _resync?.cancel();
    _resync = null;
    PushService.received.removeListener(_onPush);
    await _eventSub?.cancel();
    _eventSub = null;
    await _sse?.dispose();
    _sse = null;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_teardown());
    super.dispose();
  }
}

final kitchenDisplayProvider = StateNotifierProvider.autoDispose<
    KitchenDisplayNotifier, KitchenDisplayState>((ref) {
  final repo = ref.watch(kitchenRepositoryProvider);
  // Non-owner dikunci BE ke cabang token; owner yang sudah switch cabang juga
  // punya branchId. Owner tanpa cabang aktif tidak boleh membuka layar ini
  // (halaman meminta pilih cabang dulu).
  final branchId = ref.watch(authProvider).branchId;
  return KitchenDisplayNotifier(
    repo,
    branchId,
    silenceAlarm: (tag) => unawaited(PushService.cancelTag(tag)),
    onDutyChanged: () => ref.invalidate(myDayProvider),
  );
});
