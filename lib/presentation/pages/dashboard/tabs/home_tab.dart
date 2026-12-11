import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pos_mobile/core/auth/role_access.dart';
import 'package:pos_mobile/data/models/dashboard_model.dart';
import 'package:pos_mobile/data/models/dashboard_operational_model.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';
import 'package:pos_mobile/presentation/providers/branch_provider.dart';
import 'package:pos_mobile/presentation/providers/dashboard_operational_provider.dart';
import 'package:pos_mobile/presentation/providers/kpi_provider.dart';
import 'package:pos_mobile/presentation/widgets/branch_switch_sheet.dart';
import 'package:pos_mobile/presentation/widgets/photo_checklist_card.dart';
import 'package:pos_mobile/presentation/widgets/live_session_card.dart';
import 'package:pos_mobile/presentation/widgets/courier_notice_card.dart';
import 'package:pos_mobile/presentation/pages/kpi/directives_page.dart';
import 'package:pos_mobile/theme/app_theme.dart';
import 'package:pos_mobile/utils/currency.dart';

class HomeTab extends ConsumerStatefulWidget {
  const HomeTab({super.key});

  @override
  ConsumerState<HomeTab> createState() => _HomeTabState();
}

class _HomeTabState extends ConsumerState<HomeTab> {
  /// Grafik Hari Ini dimuat ulang tiap menit selama Beranda terbuka (revisi
  /// owner 8 Des, P8). Hanya saat Beranda di depan dan app tidak di latar.
  Timer? _refresh;

  @override
  void initState() {
    super.initState();
    _refresh = Timer.periodic(const Duration(minutes: 1), (_) {
      if (!mounted) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
      if (ModalRoute.of(context)?.isCurrent == false) return;
      ref.invalidate(dashboardProvider);
    });
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Dashboard adaptif per-role (GET /dashboard, revisi BE 2026-06-29).
    final dashboardAsync = ref.watch(dashboardProvider);

    return Scaffold(
      backgroundColor: AppTheme.bgLight,
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: () async {
            ref.invalidate(dashboardProvider);
            if (canUsePhotoChecklist(ref.read(authProvider).held)) ref.invalidate(myChecklistProvider);
            if (canDoLive(ref.read(authProvider).held)) ref.invalidate(myLiveSessionsProvider);
            if (canSeeDirectives(ref.read(authProvider).held)) ref.invalidate(myDirectivesProvider);
            if (canSeeCourierNotice(ref.read(authProvider).held)) ref.invalidate(courierNoticeProvider);
          },
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: const EdgeInsets.all(20),
                physics: const AlwaysScrollableScrollPhysics(),
                children: [
                  const _Header(),
                  const SizedBox(height: 14),
                  // Ceklis foto shift ini yang belum terkirim (Tahap 6).
                  const PhotoChecklistCard(),
                  // Jadwal Live TikTok hari ini (revisi KPI 11 Nov, C3.4).
                  const LiveSessionCard(),
                  // Arahan SPV yang belum dikerjakan (leader, SPV-A2).
                  const DirectivesCard(),
                  // Besok semua kurir libur → ajukan pick up (leader, T2).
                  const CourierNoticeCard(),
                  dashboardAsync.when(
                    data: (data) => _DashboardSections(data: data),
                    loading: () => const _DashboardSkeleton(),
                    error: (e, _) => Column(
                      children: [
                        const SizedBox(height: 24),
                        _ErrorCard(
                          message: e.toString(),
                          onRetry: () => ref.invalidate(dashboardProvider),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Merangkai section dashboard sesuai data yang dikirim BE untuk role aktif.
class _DashboardSections extends ConsumerWidget {
  final DashboardData data;
  const _DashboardSections({required this.data});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sections = <Widget>[];
    final op = data.operational;

    if (op != null) {
      sections.add(
        _RevenueChartCard(
          title: "Grafik Hari Ini",
          chart: op.chart,
          primaryTransactionType: op.primaryTransactionType,
        ),
      );
      // Ringkasan 3 metrik: Total Penjualan − Pengeluaran = Bersih.
      // Total Penjualan diambil dari shift berjalan (current_shift.total_sales)
      // agar konsisten dengan kartu Shift; fallback ke operasional bila tak ada
      // shift aktif. Bersih dihitung penjualan − pengeluaran.
      final penjualan =
          data.currentShift?.totalSales ?? op.primarySales.totalAmountNum;
      final pengeluaran = op.expenses.totalAmountNum;
      final bersih = penjualan - pengeluaran;
      sections.add(const SizedBox(height: 12));
      sections.add(
        Row(
          children: [
            _statTile(
              'Total Penjualan',
              formatRupiah(penjualan),
              AppTheme.brandBlue,
            ),
            const SizedBox(width: 10),
            _statTile('Pengeluaran', formatRupiah(pengeluaran), Colors.red),
            const SizedBox(width: 10),
            _statTile(
              'Bersih',
              formatRupiah(bersih),
              bersih < 0 ? AppTheme.danger : Colors.teal,
            ),
          ],
        ),
      );
    }

    if (data.currentShift != null) {
      sections.add(const SizedBox(height: 12));
      sections.add(_ShiftCard(
        shift: data.currentShift!,
        showExpected: canSeeCashDifference(ref.watch(authProvider).held),
      ));
    }

    // Rekap per-shift (kasir & leader). Hanya untuk rentang 1 hari (from == to);
    // key null bila BE tak mengirimnya. Array kosong tetap dirender (info kosong).
    if (data.shiftsSummary != null) {
      sections.add(const SizedBox(height: 12));
      sections.add(_ShiftsSummaryCard(rows: data.shiftsSummary!));
    }

    if (data.profit != null) {
      sections.add(const SizedBox(height: 12));
      sections.add(_ProfitCard(profit: data.profit!));
    }

    if (data.payments.isNotEmpty) {
      sections.add(const SizedBox(height: 12));
      sections.add(_PaymentsCard(rows: data.payments));
    }

    if (data.topProducts.isNotEmpty) {
      sections.add(const SizedBox(height: 12));
      sections.add(_TopProductsCard(rows: data.topProducts));
    }

    if (data.perBranch.isNotEmpty) {
      sections.add(const SizedBox(height: 12));
      sections.add(_PerBranchCard(rows: data.perBranch));
    }

    if (data.teamAttendance.isNotEmpty) {
      sections.add(const SizedBox(height: 12));
      sections.add(_TeamAttendanceCard(rows: data.teamAttendance));
    }

    if (data.attendanceToday != null) {
      sections.add(const SizedBox(height: 12));
      sections.add(_AttendanceTodayCard(day: data.attendanceToday!));
    }

    if (data.attendanceHistory.isNotEmpty) {
      sections.add(const SizedBox(height: 12));
      sections.add(_AttendanceHistoryCard(rows: data.attendanceHistory));
    }

    if (data.recentTransactions.isNotEmpty) {
      sections.add(const SizedBox(height: 12));
      sections.add(_RecentTransactionsCard(rows: data.recentTransactions));
    }

    if (sections.isEmpty) {
      sections.add(const _EmptyDashboard());
    }

    return Column(children: sections);
  }
}

/// Label interval grafik dari server.
String chartIntervalLabel(String? interval) {
  switch (interval) {
    case '15min':
      return 'per 15 menit';
    case 'hour':
      return 'per jam';
    case '3hour':
      return 'per 3 jam';
  }
  return (interval ?? '').toString();
}

/// Grafik per 15 menit (P8) berisi 96 titik sehari. Yang digambar hanya dari
/// satu titik sebelum penjualan pertama sampai titik yang sedang berjalan,
/// supaya jam kosong tengah malam tidak memipihkan garisnya. Tanpa penjualan
/// sama sekali = daftar asli (kartu kosong tetap tampil seperti dulu).
List<DashboardOperationalChartPoint> trimChartPoints(List<DashboardOperationalChartPoint> points, DateTime now) {
  if (points.length <= 24) return points;
  final first = points.indexWhere((p) => p.revenueTotalNum != 0 || p.transactionsTotal > 0);
  if (first < 0) return const [];
  var last = points.lastIndexWhere((p) => !p.time.isAfter(now));
  final lastSale = points.lastIndexWhere((p) => p.revenueTotalNum != 0 || p.transactionsTotal > 0);
  if (last < lastSale) last = lastSale;
  final start = first > 0 ? first - 1 : 0;
  return points.sublist(start, last + 1);
}

class _RevenueChartCard extends StatelessWidget {
  final String title;
  final DashboardOperationalChart? chart;
  final String? primaryTransactionType;

  const _RevenueChartCard({
    required this.title,
    required this.chart,
    required this.primaryTransactionType,
  });

  @override
  Widget build(BuildContext context) {
    final points = trimChartPoints(chart?.points ?? const <DashboardOperationalChartPoint>[], DateTime.now());
    if (points.isEmpty) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppTheme.borderLight),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                color: AppTheme.textPrimary,
                fontSize: 14,
              ),
            ),
            const SizedBox(height: 28),
            const Center(
              child: Text(
                'Belum ada transaksi di shift ini',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.textSecondary,
                ),
              ),
            ),
            const SizedBox(height: 28),
          ],
        ),
      );
    }

    final primaryValues = points.map((e) => e.primaryRevenueNum).toList();
    final totalValues = points.map((e) => e.revenueTotalNum).toList();

    bool hasPrimary = false;
    for (final v in primaryValues) {
      if (v != 0) {
        hasPrimary = true;
        break;
      }
    }

    final values = hasPrimary ? primaryValues : totalValues;
    num maxValue = 0;
    num sumValue = 0;
    for (final v in values) {
      if (v > maxValue) maxValue = v;
      sumValue += v;
    }
    if (maxValue <= 0) maxValue = 1;

    final intervalText = chartIntervalLabel(chart?.interval);
    final primaryText = (primaryTransactionType ?? '').isEmpty
        ? null
        : primaryTransactionType!.toUpperCase();
    final subtitle = <String>[
      if (intervalText.isNotEmpty) intervalText,
      if (primaryText != null) "Primary $primaryText",
    ].join(" • ");

    final timeFmt = DateFormat('HH:mm', 'id_ID');
    final startLabel = timeFmt.format(points.first.time.toLocal());
    final midLabel = timeFmt.format(points[points.length ~/ 2].time.toLocal());
    final endLabel = timeFmt.format(points.last.time.toLocal());

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontWeight: FontWeight.w900,
                        color: AppTheme.textPrimary,
                        fontSize: 14,
                      ),
                    ),
                    if (subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppTheme.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Text(
                formatRupiah(sumValue),
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w900,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 140,
            width: double.infinity,
            child: CustomPaint(
              painter: _RevenueLineChartPainter(
                values: values,
                maxValue: maxValue,
                color: AppTheme.brandBlue,
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (points.length == 1)
            Center(
              child: Text(
                startLabel,
                style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: AppTheme.textSecondary,
                ),
              ),
            )
          else
            Row(
              children: [
                Text(
                  startLabel,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const Spacer(),
                Text(
                  midLabel,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecondary,
                  ),
                ),
                const Spacer(),
                Text(
                  endLabel,
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _RevenueLineChartPainter extends CustomPainter {
  final List<num> values;
  final num maxValue;
  final Color color;

  const _RevenueLineChartPainter({
    required this.values,
    required this.maxValue,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;

    final linePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..strokeCap = StrokeCap.round;

    final fillPaint = Paint()
      ..color = color.withOpacity(0.16)
      ..style = PaintingStyle.fill;

    final dotPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final count = values.length;
    if (count == 0) return;

    final left = 2.0;
    final top = 6.0;
    final right = size.width - 2.0;
    final bottom = size.height - 8.0;
    final w = (right - left).clamp(0.0, double.infinity);
    final h = (bottom - top).clamp(0.0, double.infinity);

    for (var i = 0; i < 4; i++) {
      final y = top + (h / 3) * i;
      bgPaint.color = AppTheme.borderLight.withOpacity(0.7);
      canvas.drawLine(Offset(left, y), Offset(right, y), bgPaint);
    }

    // Posisi x: 1 titik → di tengah (hindari bagi-nol), >1 → dibagi rata.
    double dx(int i) => count == 1 ? left + w / 2 : left + (w * i / (count - 1));
    double dy(num v) => top + (h * (1 - (v / maxValue).clamp(0.0, 1.0)));

    // Garis + area hanya bila ada minimal 2 titik.
    if (count >= 2) {
      final path = Path();
      final fillPath = Path();
      for (var i = 0; i < count; i++) {
        final x = dx(i);
        final y = dy(values[i]);
        if (i == 0) {
          path.moveTo(x, y);
          fillPath.moveTo(x, bottom);
          fillPath.lineTo(x, y);
        } else {
          path.lineTo(x, y);
          fillPath.lineTo(x, y);
        }
      }
      fillPath.lineTo(right, bottom);
      fillPath.close();

      canvas.drawPath(fillPath, fillPaint);
      canvas.drawPath(path, linePaint);
    }

    // Dot di tiap titik agar 1 titik tunggal pun tetap terlihat.
    for (var i = 0; i < count; i++) {
      canvas.drawCircle(Offset(dx(i), dy(values[i])), 4, dotPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _RevenueLineChartPainter oldDelegate) {
    if (oldDelegate.maxValue != maxValue) return true;
    if (oldDelegate.color != color) return true;
    if (oldDelegate.values.length != values.length) return true;
    for (var i = 0; i < values.length; i++) {
      if (oldDelegate.values[i] != values[i]) return true;
    }
    return false;
  }
}

class _Header extends ConsumerWidget {
  const _Header();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentBranch = ref.watch(currentBranchProvider);
    final accent = Theme.of(context).colorScheme.primary;
    // Owner & SPV memilih cabang sendiri. Role lain cabangnya ikut jadwal hari
    // ini (31 Okt 2026): nama outletnya tetap tampil, tanpa pemilih.
    final canSwitch = canSwitchBranch(ref.watch(authProvider).held);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Beranda",
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: AppTheme.textPrimary,
              ),
            ),
            SizedBox(height: 2),
            Text(
              "Ringkasan operasional",
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: AppTheme.textSecondary,
              ),
            ),
          ],
        ),
        if (canSwitch || currentBranch != null) ...[
          const SizedBox(height: 10),
          InkWell(
            borderRadius: BorderRadius.circular(999),
            onTap: canSwitch ? () => showBranchSwitchSheet(context) : null,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(
                color: currentBranch != null
                    ? accent.withOpacity(0.08)
                    : Colors.white,
                border: Border.all(
                  color: currentBranch != null
                      ? accent.withOpacity(0.35)
                      : AppTheme.borderLight,
                ),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.store_outlined,
                    size: 15,
                    color: currentBranch != null
                        ? accent
                        : AppTheme.textSecondary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    currentBranch?.name ?? 'Pilih Cabang',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: currentBranch != null
                          ? accent
                          : AppTheme.textSecondary,
                    ),
                  ),
                  if (canSwitch) ...[
                    const SizedBox(width: 4),
                    Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: currentBranch != null
                          ? accent
                          : AppTheme.textSecondary,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _ErrorCard extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorCard({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.error_outline, color: AppTheme.danger),
              SizedBox(width: 8),
              Text(
                "Gagal memuat dashboard",
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: AppTheme.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            message,
            style: const TextStyle(
              color: AppTheme.textSecondary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: onRetry,
                  icon: const Icon(Icons.refresh),
                  label: const Text("Coba Lagi"),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DashboardSkeleton extends StatelessWidget {
  const _DashboardSkeleton();

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: Container(
                height: 110,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppTheme.borderLight),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Container(
                height: 110,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppTheme.borderLight),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: Container(
                height: 110,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppTheme.borderLight),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Container(
                height: 110,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppTheme.borderLight),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ───────────────────────── Section cards (dashboard adaptif) ──────────────

/// Kontainer kartu section dengan judul + opsi widget kanan + isi.
class _SectionCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final List<Widget> children;
  final Widget? trailing;

  const _SectionCard({
    required this.title,
    required this.icon,
    required this.children,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: AppTheme.brandBlue.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, size: 16, color: AppTheme.brandBlue),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: const TextStyle(
                    fontWeight: FontWeight.w900,
                    color: AppTheme.textPrimary,
                    fontSize: 14,
                  ),
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}

/// Daftar baris dengan pemisah tipis antar item.
Widget _separated(List<Widget> rows) {
  final out = <Widget>[];
  for (var i = 0; i < rows.length; i++) {
    out.add(rows[i]);
    if (i != rows.length - 1) {
      out.add(Divider(height: 1, color: AppTheme.borderLight.withOpacity(0.7)));
    }
  }
  return Column(children: out);
}

/// Baris label-nilai standar (label kiri abu, nilai kanan tebal).
Widget _lineRow(
  String label,
  String value, {
  bool strong = false,
  Color? valueColor,
  Widget? leading,
}) {
  return Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Row(
      children: [
        if (leading != null) ...[leading, const SizedBox(width: 10)],
        Expanded(
          child: Text(
            label,
            style: const TextStyle(
              fontSize: 13,
              color: AppTheme.textSecondary,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 12),
        Text(
          value,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: strong ? FontWeight.w900 : FontWeight.w700,
            color: valueColor ?? AppTheme.textPrimary,
          ),
        ),
      ],
    ),
  );
}

/// Kartu metrik ringkas untuk trio ringkasan (Penjualan/Pengeluaran/Bersih).
/// Nilai di-scale-down agar nominal besar tetap muat saat 3 kartu sejajar.
Widget _statTile(String label, String value, Color color) {
  return Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w700,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 8),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w900,
                color: color,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

/// Blok angka besar berlatar tinted (untuk metrik penting).
Widget _metricTile(String label, String value, Color color) {
  return Expanded(
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withOpacity(0.18)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppTheme.textSecondary,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
        ],
      ),
    ),
  );
}

Widget _statusChip(String text, {required bool positive}) {
  final c = positive ? const Color(0xFF16A34A) : AppTheme.textSecondary;
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
    decoration: BoxDecoration(
      color: c.withOpacity(0.12),
      borderRadius: BorderRadius.circular(999),
    ),
    child: Text(
      text,
      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: c),
    ),
  );
}

String _shiftStatusLabel(String s) {
  switch (s.toLowerCase()) {
    case 'open':
      return 'Terbuka';
    case 'closed':
      return 'Ditutup';
    default:
      return s.isEmpty ? '-' : s;
  }
}

/// Rekap per-shift dalam sehari: total item terjual + jumlah transaksi.
/// Baris "Total" dihitung sendiri di FE (jumlahkan semua elemen array).
class _ShiftsSummaryCard extends StatelessWidget {
  final List<DashboardShiftSummary> rows;
  const _ShiftsSummaryCard({required this.rows});

  @override
  Widget build(BuildContext context) {
    final totalItems = rows.fold<int>(0, (s, r) => s + r.totalItems);
    final totalTx = rows.fold<int>(0, (s, r) => s + r.transactionCount);

    return _SectionCard(
      title: 'Rekap per Shift',
      icon: Icons.compare_arrows_rounded,
      children: [
        _summaryHeader(),
        Divider(height: 1, color: AppTheme.borderLight.withOpacity(0.7)),
        if (rows.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Belum ada shift hari ini',
              style: TextStyle(
                fontSize: 13,
                color: AppTheme.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          )
        else ...[
          ...rows.map(
            (r) => _summaryRow(
              r.shiftName,
              r.totalItems.toString(),
              r.transactionCount.toString(),
            ),
          ),
          Divider(height: 1, color: AppTheme.borderLight.withOpacity(0.7)),
          _summaryRow(
            'Total',
            totalItems.toString(),
            totalTx.toString(),
            strong: true,
          ),
        ],
      ],
    );
  }

  Widget _summaryHeader() {
    return const Padding(
      padding: EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(flex: 4, child: _HeadCell('Shift')),
          Expanded(flex: 3, child: _HeadCell('Cup', end: true)),
          Expanded(flex: 3, child: _HeadCell('Transaksi', end: true)),
        ],
      ),
    );
  }

  Widget _summaryRow(
    String shift,
    String items,
    String tx, {
    bool strong = false,
  }) {
    final weight = strong ? FontWeight.w900 : FontWeight.w700;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            flex: 4,
            child: Text(
              shift,
              style: TextStyle(
                fontSize: 13,
                fontWeight: strong ? FontWeight.w900 : FontWeight.w600,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              items,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: weight,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              tx,
              textAlign: TextAlign.end,
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: weight,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _HeadCell extends StatelessWidget {
  final String text;
  final bool end;
  const _HeadCell(this.text, {this.end = false});

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      textAlign: end ? TextAlign.end : TextAlign.start,
      style: const TextStyle(
        fontSize: 11.5,
        fontWeight: FontWeight.w700,
        color: AppTheme.textSecondary,
      ),
    );
  }
}

class _ShiftCard extends StatelessWidget {
  final DashboardShift shift;

  /// Selisih hanya untuk leader ke atas dan finance (revisi owner 21 Nov
  /// 2026, tutup shift buta). Kas Seharusnya tidak tampil lagi (8 Des, P1).
  final bool showExpected;
  const _ShiftCard({required this.shift, required this.showExpected});

  @override
  Widget build(BuildContext context) {
    final isOpen = shift.isOpen;
    return _SectionCard(
      title: 'Shift Berjalan',
      icon: Icons.point_of_sale_outlined,
      trailing: _statusChip(_shiftStatusLabel(shift.status), positive: isOpen),
      children: [
        _separated([
          if (shift.shiftName.isNotEmpty) _lineRow('Shift', shift.shiftName),
          _lineRow('Kasir', shift.cashierName),
          _lineRow('Modal Awal', formatRupiah(shift.openingCash)),
          _lineRow('Cash', formatRupiah(shift.cashSales)),
          _lineRow('Pengeluaran', '- ${formatRupiah(shift.totalExpense)}'),
          // Kas Seharusnya dibuang untuk semua role (revisi owner 8 Des, P1).
          // Metode cash sudah ditampilkan sebagai baris "Cash" di atas
          // (cash_sales), jadi di rincian pembayaran cukup metode non-cash.
          ...shift.payments
              .where((p) => p.method.toLowerCase() != 'cash')
              .map(
                (p) => _lineRow(p.method.toUpperCase(), formatRupiah(p.total)),
              ),
          // Terisi hanya setelah shift ditutup.
          if (shift.closingCash != null)
            _lineRow('Kas Akhir', formatRupiah(shift.closingCash!)),
          if (showExpected && shift.difference != null)
            _lineRow(
              'Selisih',
              formatRupiah(shift.difference!),
              valueColor: shift.difference! < 0
                  ? AppTheme.danger
                  : const Color(0xFF16A34A),
            ),
        ]),
      ],
    );
  }
}

class _ProfitCard extends StatelessWidget {
  final DashboardProfit profit;
  const _ProfitCard({required this.profit});

  @override
  Widget build(BuildContext context) {
    final positive = profit.netProfit >= 0;
    return _SectionCard(
      title: 'Laba Rugi',
      icon: Icons.trending_up,
      children: [
        _metricTile(
          'Laba Bersih',
          formatRupiah(profit.netProfit),
          positive ? const Color(0xFF16A34A) : AppTheme.danger,
        ),
        const SizedBox(height: 6),
        _separated([
          _lineRow('Pendapatan', formatRupiah(profit.revenue)),
          _lineRow('HPP (COGS)', formatRupiah(profit.cogs)),
          _lineRow('Laba Kotor', formatRupiah(profit.grossProfit)),
          _lineRow('Pengeluaran', formatRupiah(profit.expenses)),
        ]),
      ],
    );
  }
}

class _PaymentsCard extends StatelessWidget {
  final List<DashboardPaymentRow> rows;
  const _PaymentsCard({required this.rows});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Pembayaran',
      icon: Icons.payments_outlined,
      children: [
        _separated(
          rows
              .map(
                (r) => _lineRow(
                  r.count > 0
                      ? '${r.method.toUpperCase()} · ${r.count}x'
                      : r.method.toUpperCase(),
                  formatRupiah(r.total),
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

class _TopProductsCard extends StatelessWidget {
  final List<DashboardTopProduct> rows;
  const _TopProductsCard({required this.rows});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Produk Terlaris',
      icon: Icons.star_outline,
      children: [
        _separated([
          for (var i = 0; i < rows.length; i++)
            _lineRow(
              rows[i].qty > 0
                  ? '${rows[i].displayName} · ${rows[i].qty}x'
                  : rows[i].displayName,
              formatRupiah(rows[i].total),
              leading: _rankBadge(i + 1),
            ),
        ]),
      ],
    );
  }
}

Widget _rankBadge(int n) {
  return Container(
    width: 22,
    height: 22,
    alignment: Alignment.center,
    decoration: BoxDecoration(
      color: AppTheme.brandBlue.withOpacity(0.12),
      borderRadius: BorderRadius.circular(7),
    ),
    child: Text(
      '$n',
      style: const TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w900,
        color: AppTheme.brandBlue,
      ),
    ),
  );
}

class _PerBranchCard extends StatelessWidget {
  final List<DashboardBranchRow> rows;
  const _PerBranchCard({required this.rows});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Per Cabang',
      icon: Icons.store_mall_directory_outlined,
      children: [
        _separated(
          rows
              .map(
                (r) => _lineRow(
                  r.transactions > 0
                      ? '${r.name} · ${r.transactions} trx'
                      : r.name,
                  formatRupiah(r.sales),
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

class _TeamAttendanceCard extends StatelessWidget {
  final List<DashboardAttendanceRow> rows;
  const _TeamAttendanceCard({required this.rows});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Absensi Tim',
      icon: Icons.groups_outlined,
      children: [_separated(rows.map(_attendanceTile).toList())],
    );
  }

  Widget _attendanceTile(DashboardAttendanceRow r) {
    // Rangkuman ringkas: hadir + catatan (tanpa checkout / di luar radius).
    final notes = <String>[
      if (r.noCheckoutDays > 0) '${r.noCheckoutDays}x tanpa pulang',
      if (r.outsideRadiusDays > 0) '${r.outsideRadiusDays}x luar radius',
    ].join(' · ');
    final sub = <String>[
      if (r.role.isNotEmpty) r.role.toUpperCase(),
      if (notes.isNotEmpty) notes,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  r.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: r.noCheckoutDays > 0 || r.outsideRadiusDays > 0
                          ? AppTheme.danger
                          : AppTheme.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 12),
          Text(
            '${r.totalDays} hari',
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w900,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

String _hm(DateTime? dt) {
  if (dt == null) return '-';
  final l = dt.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

String _dmy(DateTime? dt) {
  if (dt == null) return '-';
  final l = dt.toLocal();
  return '${l.day.toString().padLeft(2, '0')}/${l.month.toString().padLeft(2, '0')}/${l.year}';
}

class _AttendanceTodayCard extends StatelessWidget {
  final DashboardAttendanceDay day;
  const _AttendanceTodayCard({required this.day});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Absensi Hari Ini',
      icon: Icons.fingerprint,
      trailing: _statusChip(
        !day.hasCheckedIn
            ? 'Belum absen'
            : (day.hasCheckedOut ? 'Sudah pulang' : 'Sedang bekerja'),
        positive: day.hasCheckedIn,
      ),
      children: [
        if (!day.hasCheckedIn)
          _lineRow('Status', 'Belum absen masuk')
        else
          _separated([
            _lineRow('Absen Masuk', _hm(day.checkInAt)),
            _lineRow(
              'Absen Pulang',
              day.hasCheckedOut ? _hm(day.checkOutAt) : 'Belum',
            ),
            if (day.shift.isNotEmpty) _lineRow('Shift', day.shift),
          ]),
      ],
    );
  }
}

class _AttendanceHistoryCard extends StatelessWidget {
  final List<DashboardAttendanceDay> rows;
  const _AttendanceHistoryCard({required this.rows});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Riwayat Absensi',
      icon: Icons.history,
      children: [
        _separated(
          rows
              .map(
                (r) => _lineRow(
                  _dmy(r.date),
                  '${_hm(r.checkInAt)} - ${r.hasCheckedOut ? _hm(r.checkOutAt) : '...'}',
                ),
              )
              .toList(),
        ),
      ],
    );
  }
}

class _RecentTransactionsCard extends StatelessWidget {
  final List<DashboardRecentTx> rows;
  const _RecentTransactionsCard({required this.rows});

  @override
  Widget build(BuildContext context) {
    return _SectionCard(
      title: 'Transaksi Terakhir',
      icon: Icons.receipt_long_outlined,
      children: [_separated(rows.map(_txTile).toList())],
    );
  }

  Widget _txTile(DashboardRecentTx r) {
    final title = r.customerName != null && r.customerName!.isNotEmpty
        ? r.customerName!
        : r.invoiceNo;
    final sub = <String>[
      if (r.customerName != null && r.customerName!.isNotEmpty) r.invoiceNo,
      if (r.createdAt != null) _hm(r.createdAt),
      if (r.paymentMethod.isNotEmpty) r.paymentMethod.toUpperCase(),
      if (r.actorName != null) r.actorName!,
    ].join(' · ');

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppTheme.brandBlue.withOpacity(0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.receipt_outlined,
              size: 17,
              color: AppTheme.brandBlue,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textPrimary,
                  ),
                ),
                if (sub.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    sub,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: 10),
          Text(
            formatRupiah(r.total),
            style: const TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w900,
              color: AppTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyDashboard extends StatelessWidget {
  const _EmptyDashboard();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.borderLight),
      ),
      child: const Column(
        children: [
          Icon(
            Icons.dashboard_outlined,
            size: 36,
            color: AppTheme.textSecondary,
          ),
          SizedBox(height: 10),
          Text(
            'Belum ada data untuk ditampilkan',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: AppTheme.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}
