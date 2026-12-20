import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:intl/intl.dart';

import 'package:pos_mobile/core/auth/role_access.dart';
import 'package:pos_mobile/data/models/attendance_model.dart';
import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/models/my_day_model.dart';
import 'package:pos_mobile/presentation/providers/attendance_provider.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';

/// Tugas kasir hari ini di [branchId]: true = ada shift bertugas kasir (atau
/// kasir & penyaji), false = semua shift di sana bertugas penyaji, null = tidak
/// ada jadwal di cabang itu. Selama lembur berjalan di cabang itu, posisi
/// lemburnya yang menentukan (bug K8). Cerminan `CrewMayWork` di BE.
bool? cashierDutyOf(MyDay day, int? branchId) {
  final here = day.dutiesAtBranch(branchId);
  if (here.isEmpty) return null;
  return here.any(ScheduleDuty.holdsCashier);
}

/// Tugas terakhir yang diketahui, per tanggal dan cabang — supaya POS tetap
/// terbuka (atau tetap tertutup) saat jualan offline. Logout menghapusnya
/// bersama token.
class DutyCache {
  static const _storage = FlutterSecureStorage();
  static const _key = 'CASHIER_DUTY';

  static Future<void> write(String date, int? branchId, bool? duty) =>
      _storage.write(key: _key, value: '$date|${branchId ?? ''}|${duty ?? ''}');

  static Future<bool?> read(String date, int? branchId) async {
    final raw = await _storage.read(key: _key);
    if (raw == null) return null;
    final parts = raw.split('|');
    if (parts.length != 3 || parts[0] != date || parts[1] != '${branchId ?? ''}') return null;
    return parts[2] == 'true' ? true : (parts[2] == 'false' ? false : null);
  }
}

/// Tugas kasir hari ini untuk karyawan yang menunya mengikuti tugas. Role lain
/// tidak pernah dibaca (null), jadi tidak ada permintaan tambahan untuk mereka.
final cashierDutyProvider = FutureProvider<bool?>((ref) async {
  final auth = ref.watch(authProvider);
  if (!isDutyGated(auth.held)) return null;
  final today = DateFormat('yyyy-MM-dd').format(DateTime.now());
  try {
    final day = await ref.watch(myDayProvider.future);
    final duty = cashierDutyOf(day, auth.branchId);
    await DutyCache.write(today, auth.branchId, duty);
    return duty;
  } catch (_) {
    return DutyCache.read(today, auth.branchId);
  }
});

/// Fitur yang terbuka hari ini. Selama tugas belum terbaca, menu tidak
/// dikurangi: server tetap menolak POS untuk penyaji.
final todayFeaturesProvider = Provider<Set<AppFeature>>((ref) {
  final auth = ref.watch(authProvider);
  final duty = ref.watch(cashierDutyProvider).valueOrNull;
  return featuresForToday(auth.role, auth.held, cashierDuty: duty);
});

/// Tampilan monitoring dari tugas hari ini. Tanpa tugas yang terbaca, keduanya
/// terbuka: sama seperti menu, tidak dikurangi selama tugas belum diketahui.
Set<KitchenView> kitchenViewsForDuties(Iterable<String?> duties) {
  final views = <KitchenView>{
    if (duties.any(ScheduleDuty.holdsServer)) KitchenView.server,
    if (duties.any(ScheduleDuty.holdsCashier)) KitchenView.cashier,
  };
  return views.isEmpty ? KitchenView.values.toSet() : views;
}

/// Serah tugas izin keluar di cabang aktif (no. 106), atau null.
final kitchenHandoverProvider = Provider<MyDayHandover?>((ref) {
  final branchId = ref.watch(authProvider.select((s) => s.branchId));
  return ref.watch(myDayProvider).valueOrNull?.handoverAtBranch(branchId);
});

/// Karyawan melihat tampilan sesuai tugasnya di cabang aktif hari ini; selama
/// lembur berjalan di sana, sesuai posisi lemburnya (bug K8). Tugas yang
/// diserahkan saat izin keluar pindah ke penerimanya (no. 106), jadi hasilnya
/// KOSONG bagi yang sedang menyerahkan. Owner, SPV, leader, dan produksi tidak
/// bertugas lewat jadwal kasir/penyaji, jadi keduanya terbuka.
final kitchenViewsProvider = Provider<Set<KitchenView>>((ref) {
  final auth = ref.watch(authProvider);
  if (!isDutyGated(auth.held)) return KitchenView.values.toSet();
  final day = ref.watch(myDayProvider).valueOrNull;
  if (day == null) return KitchenView.values.toSet();
  final duties = day.monitoringDutiesAtBranch(auth.branchId);
  if (duties.isEmpty && (day.handoverAtBranch(auth.branchId)?.isHandedOver ?? false)) return const {};
  return kitchenViewsForDuties(duties);
});

/// Pita monitoring kasir di kepala Pilih Produk (revisi owner 21 Nov 2026):
/// untuk yang bertugas kasir di cabang aktif.
final showKitchenStripProvider = Provider<bool>((ref) {
  if (ref.watch(authProvider.select((s) => s.branchId)) == null) return false;
  return ref.watch(kitchenViewsProvider).contains(KitchenView.cashier);
});
