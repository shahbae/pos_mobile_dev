import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../models/shipment_model.dart';
import '../services/api_services.dart';

/// Kiriman gudang → outlet (BE Stasiun 4).
///
/// Sisi outlet saja: melihat apa yang datang, lalu menerima atau menolaknya.
/// Menerbitkan surat jalan dan menariknya ada di web admin — app ini sengaja
/// tidak memanggil keduanya meski endpoint-nya ada.
class ShipmentRepository {
  final ApiService api;
  ShipmentRepository(this.api);

  /// Daftar kiriman untuk cabang aktif. Cakupannya diurus BE dari token, jadi
  /// app tidak perlu mengirim branch_id.
  Future<List<Shipment>> getShipments({String? status}) async {
    try {
      final res = await api.dio.get('/shipments', queryParameters: {
        if (status != null && status.isNotEmpty) 'status': status,
        'limit': 100,
      });
      debugPrint('[ShipmentRepo] list status=${res.statusCode}');
      final data = res.data['data'];
      final items = (data is Map) ? data['items'] : null;
      if (items == null || items is! List) return [];
      return items
          .map((e) => Shipment.fromJson(e as Map<String, dynamic>))
          .toList();
    } on DioException catch (e) {
      throw _msg(e, 'Gagal memuat kiriman');
    }
  }

  Future<Shipment> getShipment(int id) async {
    try {
      final res = await api.dio.get('/shipments/$id');
      return Shipment.fromJson(res.data['data'] ?? res.data);
    } on DioException catch (e) {
      throw _msg(e, 'Gagal memuat detail kiriman');
    }
  }

  /// Menerima kiriman.
  ///
  /// Stok outlet naik di sini, dan permintaan aslinya jadi selesai.
  ///
  /// [revision] = revisi yang sedang dilihat. Gudang boleh mengubah isi
  /// kiriman sebelum diterima (revisi 17 Okt 2026); server menolak (409) bila
  /// layar ini memuat isi yang lama.
  ///
  /// [lines] = isian tiap baris. Semua baris membawa `received_qty` (revisi
  /// KPI 11 Nov, L2.B: jumlah yang diketik leader; berbeda dari surat jalan
  /// lebih dari batas = antrean Selisih Terima SPV). Baris yang rusak/
  /// kedaluwarsa (Tahap 7, PRD-C2) ikut membawa jumlahnya, dan bila ada
  /// dikirim multipart dengan foto `photo_<id baris>`; bagian itu tidak masuk
  /// stok outlet. Tanpa kerusakan dikirim JSON.
  Future<void> receive(int id, {int? revision, List<ReceiveLineInput> lines = const []}) async {
    final damaged = lines.where((d) => d.hasDamage).toList();
    final body = [
      for (final d in lines)
        {
          'id': d.line.id,
          if (d.received != null) 'received_qty': receiveQtyParam(d.receivedBase),
          if (d.hasDamage) 'damaged_qty': receiveQtyParam(d.damagedBase),
          if (d.hasDamage) 'expired_qty': receiveQtyParam(d.expiredBase),
        },
    ];
    try {
      if (damaged.isEmpty) {
        await api.dio.post(
          '/shipments/$id/receive',
          data: {'revision': ?revision, if (body.isNotEmpty) 'lines': body},
        );
        return;
      }
      final form = FormData.fromMap({
        if (revision != null) 'revision': '$revision',
        'lines': jsonEncode(body),
      });
      for (final d in damaged) {
        form.files.add(MapEntry(
          'photo_${d.line.id}',
          MultipartFile.fromBytes(d.photo!, filename: 'rusak-$id-${d.line.id}.jpg'),
        ));
      }
      await api.dio.post(
        '/shipments/$id/receive',
        data: form,
        options: Options(contentType: 'multipart/form-data', sendTimeout: const Duration(seconds: 90)),
      );
    } on DioException catch (e) {
      throw _msg(e, 'Gagal menerima kiriman');
    }
  }

  /// Foto barang saat diterima (revisi 8 Des R3) — wajib sebelum [receive];
  /// tanpa foto server membalas 422 `receive_photo_required`. Boleh diulang:
  /// foto terakhir yang dipakai.
  Future<void> uploadReceivePhoto(int id, Uint8List bytes) async {
    try {
      final form = FormData.fromMap({
        'photo': MultipartFile.fromBytes(bytes, filename: 'terima-$id.jpg'),
      });
      await api.dio.post(
        '/shipments/$id/receive-photo',
        data: form,
        options: Options(contentType: 'multipart/form-data', sendTimeout: const Duration(seconds: 90)),
      );
    } on DioException catch (e) {
      throw _msg(e, 'Gagal mengunggah foto terima');
    }
  }

  /// Menolak seluruh kiriman. Barang balik ke gudang dan permintaannya hidup
  /// lagi, jadi gudang bisa mengirim ulang tanpa outlet mengajukan dari nol.
  Future<void> reject(int id, String reason) async {
    try {
      await api.dio.post('/shipments/$id/reject', data: {'reason': reason});
    } on DioException catch (e) {
      throw _msg(e, 'Gagal menolak kiriman');
    }
  }

  String _msg(DioException e, String fallback) {
    final data = e.response?.data;
    final m = (data is Map) ? (data['message'] ?? data['error']) : null;
    final raw = m?.toString();
    if ((data is Map) && data['code']?.toString() == 'receive_photo_required') {
      return 'Foto barang yang diterima dulu, baru tekan Terima.';
    }
    final friendly = _friendly(raw, e.response?.statusCode);
    if (friendly != null) return friendly;
    return raw ?? '$fallback (${e.response?.statusCode ?? e.message})';
  }

  /// Pesan dari BE sudah berbahasa Indonesia dan layak ditampilkan apa adanya;
  /// yang diterjemahkan di sini hanya yang butuh saran tindakan.
  String? _friendly(String? raw, int? statusCode) {
    final lower = raw?.toLowerCase().trim();

    if (statusCode == 404) {
      return 'Kiriman tidak ditemukan di cabang yang sedang aktif. '
          'Pindah cabang dulu kalau ini milik cabang lain.';
    }
    // Isi kiriman diubah gudang sesudah layar ini dimuat: pesan server sudah
    // menyuruh memuat ulang, jangan ditimpa "sudah diputuskan".
    if (statusCode == 409 && (lower?.contains('diubah gudang') ?? false)) {
      return 'Isi kiriman ini baru saja diubah gudang. Periksa isi yang baru '
          'di layar ini sebelum menerima.';
    }
    if (statusCode == 409) {
      return 'Kiriman ini sudah diputuskan sebelumnya — mungkin rekan kerja '
          'sudah menerimanya. Muat ulang untuk melihat keadaan terbaru.';
    }
    if (lower == 'unauthorized') {
      return 'Sesi sudah berakhir. Masuk ulang lalu coba lagi.';
    }
    // 400 dari endpoint kiriman selalu berupa 'invalid request' — satu-satunya
    // pesan BE di alur ini yang masih berbahasa Inggris dan tidak menyebut
    // sebabnya. Menampilkannya apa adanya membuat kasir mengira dirinya salah
    // pencet, padahal ini kesalahan di sisi server yang tidak bisa dia benahi.
    // 400 dengan kalimat yang jelas (mis. "foto wajib untuk barang
    // rusak/expired") ditampilkan apa adanya.
    if (statusCode == 400 && lower != null && lower.isNotEmpty && lower != 'invalid request') {
      return raw;
    }
    if (statusCode == 400) {
      return 'Kiriman ini ditolak server dan bukan karena kesalahanmu. '
          'Muat ulang dulu; kalau masih sama, laporkan ke admin gudang.';
    }
    return null;
  }
}
