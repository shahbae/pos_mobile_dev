import 'package:pos_mobile/data/models/kpi_revisi_model.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:pos_mobile/data/models/kpi_model.dart';
import 'package:pos_mobile/data/repositories/kpi_repository.dart';
import 'package:pos_mobile/data/services/api_provider.dart';

final kpiRepositoryProvider = Provider<KpiRepository>((ref) {
  return KpiRepository(ref.watch(apiProvider));
});

/// Skor sendiri per periode `YYYY-MM`.
final myKpiProvider = FutureProvider.autoDispose.family<MyKpi, String>((ref, period) {
  return ref.watch(kpiRepositoryProvider).mine(period: period);
});

/// Skor tim outlet (leader).
final kpiTeamProvider = FutureProvider.autoDispose.family<KpiTeam, String>((ref, period) {
  return ref.watch(kpiRepositoryProvider).team(period: period);
});

/// Ceklis foto shift hari ini. Tidak autoDispose: kartu Beranda dan
/// pengingat Tutup Shift membacanya bergantian.
final myChecklistProvider = FutureProvider<List<ChecklistSet>>((ref) {
  return ref.watch(kpiRepositoryProvider).myChecklist();
});

/// Deep cleaning outlet minggu ini. Terpisah dari [myChecklistProvider]: galatnya
/// (mis. belum ada jadwal) tidak boleh menjatuhkan ceklis foto harian.
/// Komisi up-sell bulan ini (T4), untuk kartu di Profil.
final myUpsellCommissionProvider = FutureProvider.autoDispose<MyUpsellCommission>((ref) {
  return ref.watch(kpiRepositoryProvider).myUpsellCommission();
});

final myDeepCleanProvider = FutureProvider.autoDispose<DeepCleanSet>((ref) {
  return ref.watch(kpiRepositoryProvider).myDeepClean();
});

/// Pratinjau Kirim Setoran per tanggal operasional (YYYY-MM-DD).
final cashDepositPreviewProvider = FutureProvider.autoDispose.family<DepositPreview, String>((ref, date) {
  return ref.watch(kpiRepositoryProvider).cashDepositPreview(date);
});

final cashDepositsProvider = FutureProvider.autoDispose<List<CashDeposit>>((ref) {
  return ref.watch(kpiRepositoryProvider).cashDeposits();
});

final inspectionItemsProvider = FutureProvider.autoDispose<List<InspectionItem>>((ref) {
  return ref.watch(kpiRepositoryProvider).inspectionItems();
});

/// Jadwal sidak hari ini: SPV hanya bisa sidak di outlet jadwalnya.
final inspectionTodayProvider = FutureProvider.autoDispose<InspectionToday>((ref) {
  return ref.watch(kpiRepositoryProvider).inspectionToday();
});

final inspectionsProvider = FutureProvider.autoDispose<List<Inspection>>((ref) {
  return ref.watch(kpiRepositoryProvider).inspections();
});

// Revisi KPI 11 Nov: sesi Live (C3.4), arahan & evaluasi SPV (SPV-A2).
final myLiveSessionsProvider = FutureProvider.autoDispose<List<LiveSlot>>((ref) {
  return ref.watch(kpiRepositoryProvider).myLiveSessions();
});

final myDirectivesProvider = FutureProvider.autoDispose<List<LeaderDirective>>((ref) {
  return ref.watch(kpiRepositoryProvider).myDirectives();
});

final myEvaluationsProvider = FutureProvider.autoDispose<List<LeaderEvaluation>>((ref) {
  return ref.watch(kpiRepositoryProvider).myEvaluations();
});

/// Evaluasi harian (revisi owner 26 Nov 2026): tanggapan SPV atas laporan
/// harian leader, per bulan "yyyy-MM".
final myLeaderReportReviewsProvider = FutureProvider.autoDispose.family<List<LeaderReportReview>, String>((ref, month) {
  return ref.watch(kpiRepositoryProvider).myLeaderReportReviews(month: month);
});
