import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/services/api_provider.dart';
import 'package:pos_mobile/data/services/api_services.dart';
import 'package:pos_mobile/data/services/sse_client.dart';
import 'package:pos_mobile/presentation/providers/branch_scope.dart';

final kitchenRepositoryProvider = Provider<KitchenRepository>((ref) {
  // Ikut lahir ulang saat pindah cabang — lihat [branchScopeProvider].
  ref.watch(branchScopeProvider);
  return KitchenRepository(ref.watch(apiProvider));
});

/// Akses endpoint monitoring pesanan (KDS) di BE.
///
/// Cabang: BE mengunci non-owner ke cabang di token. Owner yang belum
/// switch cabang wajib mengirim `branch_id`, kalau tidak dijawab 400
/// ("branch_id is required").
class KitchenRepository {
  final ApiService api;
  KitchenRepository(this.api);

  /// Snapshot pesanan aktif — INI sumber kebenaran layar, bukan stream.
  /// [withSkipped]: ikut memuat pesanan Ditinggal (revisi 21 Nov) dalam
  /// satu permintaan; pemanggil memisahkannya menurut status.
  /// [withScheduled]: ikut memuat pesanan web Terjadwal (Tahap 8). Snapshot
  /// bawaan server tidak memuatnya, jadi harus diminta.
  Future<List<KitchenOrder>> listActive({int? branchId, bool withSkipped = false, bool withScheduled = false}) async {
    try {
      final res = await api.dio.get(
        '/kds/orders',
        queryParameters: {
          'status': [
            if (withScheduled) kitchenStatusScheduled,
            ...kitchenActiveStatuses,
            if (withSkipped) kitchenStatusSkipped,
          ].join(','),
          if (branchId != null) 'branch_id': branchId,
        },
      );

      final data = res.data is Map ? res.data['data'] : res.data;
      if (data is! List) return [];

      return data
          .whereType<Map>()
          .map((e) => KitchenOrder.fromJson(Map<String, dynamic>.from(e)))
          .toList();
    } on DioException catch (e) {
      debugPrint('[KitchenRepo] listActive ${e.response?.statusCode}: '
          '${e.response?.data}');
      throw _message(e, 'Gagal memuat daftar pesanan');
    }
  }

  /// Pindahkan pesanan ke status dapur berikutnya.
  Future<KitchenOrder> updateStatus(int orderId, String status) async {
    try {
      final res = await api.dio.patch(
        '/kds/orders/$orderId/status',
        data: {'status': status},
      );
      final data = res.data is Map ? res.data['data'] : res.data;
      return KitchenOrder.fromJson(Map<String, dynamic>.from(data as Map));
    } on DioException catch (e) {
      debugPrint('[KitchenRepo] updateStatus($orderId,$status) '
          '${e.response?.statusCode}: ${e.response?.data}');
      switch (e.response?.statusCode) {
        case 404:
          throw 'Pesanan tidak ditemukan di cabang ini';
        case 422:
          throw 'Pesanan belum lunas — dapur belum boleh mengerjakannya';
        default:
          throw _message(e, 'Gagal mengubah status pesanan');
      }
    }
  }

  /// Web Pickup: pelanggan sudah mengambil. [plastics] = {plastic_id: qty}
  /// (kantong saja; cup dan sealer sudah terpotong saat pesanan dibuat),
  /// [sedotans] = {sedotan_id: qty}. Jumlah 0 tidak dikirim. Mengganti pilihan
  /// yang tersimpan, bukan menambah.
  Future<void> completePickup(int pickupId, {Map<int, int> plastics = const {}, Map<int, int> sedotans = const {}}) =>
      _pickupAction(pickupId, 'complete', _packagingBody(plastics, sedotans));

  /// Web Pickup: simpan kantong & sedotan tanpa menyelesaikan pesanan. Hanya
  /// untuk pesanan yang Siap; menyimpan lagi mengganti pilihan sebelumnya.
  Future<PickupPackaging> savePickupPackaging(int pickupId, {Map<int, int> plastics = const {}, Map<int, int> sedotans = const {}}) async {
    final data = await _pickupAction(pickupId, 'packaging', _packagingBody(plastics, sedotans));
    return PickupPackaging.fromJson(data is Map ? Map<String, dynamic>.from(data) : const {});
  }

  Map<String, dynamic> _packagingBody(Map<int, int> plastics, Map<int, int> sedotans) => {
    'plastics': [
      for (final e in plastics.entries)
        if (e.value > 0) {'plastic_id': e.key, 'qty': e.value},
    ],
    'sedotans': [
      for (final e in sedotans.entries)
        if (e.value > 0) {'sedotan_id': e.key, 'qty': e.value},
    ],
  };

  /// Web Pickup: pelanggan tidak datang. Hanya sesudah jam ambil lewat.
  Future<void> markPickupNoShow(int pickupId) => _pickupAction(pickupId, 'no-show', null);

  /// Web Pickup: pesanan tidak bisa dibuat (owner, SPV, leader). Omzetnya
  /// keluar dan uangnya dikembalikan Finance.
  Future<void> markPickupFailed(int pickupId, String reason) => _pickupAction(pickupId, 'fail', {'reason': reason});

  /// Minta jatah mencetak nota pesanan yang Siap (PU13). Hanya satu HP yang
  /// mendapat true, jadi dua HP kasir tidak mencetak dua kali.
  Future<bool> claimPickupPrint(int pickupId, String device) async {
    final res = await api.dio.post('/pickup-orders/$pickupId/print-claim', data: {'device': device});
    final data = res.data is Map ? res.data['data'] : null;
    return data is Map && data['granted'] == true;
  }

  /// Hasil cetak: true = tercetak (semua HP berhenti), false = jatah dilepas.
  Future<void> finishPickupPrint(int pickupId, String device, {required bool printed}) =>
      api.dio.post('/pickup-orders/$pickupId/print-result', data: {'device': device, 'printed': printed});

  /// Pesan galat server untuk tombol Web Pickup sudah kalimat siap tampil
  /// (stok kantong kurang 422, sudah selesai / belum jam ambil 409, dst.).
  Future<dynamic> _pickupAction(int pickupId, String action, Map<String, dynamic>? body) async {
    try {
      final res = await api.dio.post('/pickup-orders/$pickupId/$action', data: body);
      return res.data is Map ? res.data['data'] : null;
    } on DioException catch (e) {
      debugPrint('[KitchenRepo] pickup $action($pickupId) ${e.response?.statusCode}: ${e.response?.data}');
      if (e.response?.statusCode == 404) throw 'Pesanan web tidak ditemukan di cabang ini';
      throw _message(e, 'Gagal memproses pesanan web');
    }
  }

  /// Buka stream SSE pesanan cabang. Pemanggil bertanggung jawab memanggil
  /// `connect()` dan `dispose()`.
  SseClient openStream({
    int? branchId,
    void Function(bool connected)? onStateChanged,
    Future<void> Function()? onUnauthorized,
  }) {
    return SseClient(
      dio: api.dio,
      path: '/kds/stream',
      queryParameters: {if (branchId != null) 'branch_id': branchId},
      onStateChanged: onStateChanged,
      onUnauthorized: onUnauthorized,
    );
  }

  String _message(DioException e, String fallback) {
    final d = e.response?.data;
    final msg = (d is Map) ? (d['message'] ?? d['error']) : null;
    return msg?.toString() ??
        '$fallback (${e.response?.statusCode ?? e.message})';
  }
}
