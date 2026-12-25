import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/presentation/providers/duty_provider.dart';
import 'package:pos_mobile/presentation/providers/kitchen_provider.dart';
import 'package:pos_mobile/presentation/providers/pickup_print_provider.dart';
import 'package:pos_mobile/presentation/widgets/kitchen_queue_strip.dart';
import 'package:pos_mobile/presentation/widgets/pickup_actions.dart';
import 'package:pos_mobile/theme/app_theme.dart';

/// Layar monitoring pesanan (Kitchen Display System).
///
/// Pesanan yang sudah lunas muncul otomatis lewat SSE; snapshot REST ditarik
/// ulang tiap koneksi pulih agar tidak ada pesanan yang hilang saat wifi putus.
///
/// Dipisah menurut tugas hari ini: penyaji menekan Mulai Buat dan Siap, kasir
/// menekan Diserahkan. Yang memegang keduanya berpindah lewat pilihan di atas.
class KitchenDisplayPage extends ConsumerStatefulWidget {
  const KitchenDisplayPage({super.key});

  @override
  ConsumerState<KitchenDisplayPage> createState() => _KitchenDisplayPageState();
}

class _KitchenDisplayPageState extends ConsumerState<KitchenDisplayPage>
    with WidgetsBindingObserver {
  /// Hanya untuk menyegarkan label durasi tunggu — TIDAK untuk menarik data.
  Timer? _ticker;

  /// Pilihan orang yang memegang dua tampilan. Null = tampilan pertama.
  KitchenView? _picked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WakelockPlus.enable();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
    // Provider dibaca setelah frame pertama supaya tidak memodifikasi state
    // saat build sedang berjalan.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startAndSilence();
    });
  }

  /// Membuka Monitoring = sudah melihat pesanan web yang naik antrean, jadi
  /// alarm "Buat sekarang" dihentikan.
  Future<void> _startAndSilence() async {
    final notifier = ref.read(kitchenDisplayProvider.notifier);
    await notifier.start();
    if (mounted) notifier.silenceVisibleWebAlarms();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Koneksi socket mati saat app di background — sambungkan ulang dari nol.
    if (state == AppLifecycleState.resumed && mounted) {
      _startAndSilence();
    }
  }

  @override
  void dispose() {
    _ticker?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    WakelockPlus.disable();
    super.dispose();
  }

  /// Cetak nota pesanan web dari kartu. Cetak otomatisnya di HP kasir, bukan di
  /// HP yang menekan Siap (PU13, `PickupPrintWatcher`); tombol ini untuk yang
  /// gagal atau belum sempat tercetak.
  Future<void> _printPickup(KitchenOrder order) async {
    final err = await ref.read(webPickupPrinterProvider)(order);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(err ?? 'Nota ${webPickupBanner(order)} tercetak.'),
        backgroundColor: err == null ? AppTheme.brandGreenDark : AppTheme.danger,
      ));
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(kitchenDisplayProvider);
    final notifier = ref.read(kitchenDisplayProvider.notifier);
    final views = ref.watch(kitchenViewsProvider);
    final handover = ref.watch(kitchenHandoverProvider);
    // Semua tugasnya sedang dipegang rekan (izin keluar, no. 106).
    final handedOver = views.isEmpty;
    final view = handedOver ? KitchenView.server : (_picked != null && views.contains(_picked) ? _picked! : views.first);
    final orders = kitchenOrdersForView(state.orders, view);
    // Peran hanya dibaca bila ada pesanan web: layar kasir biasa tidak
    // bergantung pada sesi login sama sekali (sama seperti sebelum Tahap 8).
    final hasWeb = state.scheduled.isNotEmpty || state.orders.any((o) => o.isWebPickup);
    final canFail = hasWeb && ref.watch(canMarkPickupFailedProvider);

    ref.listen<KitchenDisplayState>(kitchenDisplayProvider, (prev, next) {
      final err = next.error;
      if (err != null && err != prev?.error) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(content: Text(err), backgroundColor: AppTheme.danger),
          );
        notifier.clearError();
      }
    });

    return Scaffold(
      backgroundColor: AppTheme.bgLight,
      appBar: AppBar(
        title: const Text(
          'Monitoring Pesanan',
          style: TextStyle(fontWeight: FontWeight.w900),
        ),
        actions: [
          _ConnectionBadge(connected: state.connected),
          IconButton(
            tooltip: 'Muat ulang',
            onPressed: notifier.refresh,
            icon: const Icon(Icons.refresh),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: SafeArea(
        child: state.loading
            ? const Center(child: CircularProgressIndicator())
            : handedOver
            ? _HandedOverState(to: handover?.handedTo ?? '')
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (handover != null && handover.takenFrom.isNotEmpty) _TakenDutyBanner(label: handover.takenLabel),
                  _ViewHeader(
                    views: views,
                    view: view,
                    orders: state.orders,
                    skippedCount: state.skipped.length,
                    onPick: (v) => setState(() => _picked = v),
                    onShowSkipped: () => showSkippedOrdersSheet(context, ref),
                  ),
                  if (state.scheduled.isNotEmpty)
                    _ScheduledSection(
                      orders: state.scheduled,
                      onFail: canFail ? (o) => showPickupFailDialog(context, ref, o) : null,
                    ),
                  Expanded(
                    child: orders.isEmpty
                        ? _EmptyState(view: view, onRefresh: notifier.refresh)
                        : RefreshIndicator(
                            onRefresh: notifier.refresh,
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                // Kartu enak dibaca di ~300px; tablet landscape
                                // dapat 3–4 kolom, ponsel 1 kolom.
                                final columns =
                                    (constraints.maxWidth / 300).floor().clamp(1, 4);
                                return GridView.builder(
                                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                                  physics: const AlwaysScrollableScrollPhysics(),
                                  gridDelegate:
                                      SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: columns,
                                    mainAxisSpacing: 12,
                                    crossAxisSpacing: 12,
                                    // Pesanan web yang Siap punya baris plastik
                                    // & sedotan; daftar minumannya tetap lega.
                                    mainAxisExtent: view == KitchenView.cashier && orders.any((o) => o.isWebPickup && o.status == kitchenStatusReady) ? 324 : 280,
                                  ),
                                  itemCount: orders.length,
                                  itemBuilder: (context, i) {
                                    final order = orders[i];
                                    final web = order.isWebPickup;
                                    final cashier = view == KitchenView.cashier;
                                    // Pesanan web diserahkan lewat Selesai (pilih
                                    // kantong & sedotan), bukan Diserahkan.
                                    final webHandover = web && order.status == kitchenStatusReady;
                                    final canPrint = cashier && showPickupPrintButton(order, ref.watch(pickupPrintedHereProvider));
                                    return _OrderCard(
                                      order: order,
                                      canAdvance: kitchenViewCanAdvance(view, order.status),
                                      actionLabel: webHandover ? 'Selesai' : null,
                                      onAdvance: webHandover
                                          ? () => showPickupCompleteSheet(context, order)
                                          : () => notifier.advance(order),
                                      onPrint: canPrint ? () => _printPickup(order) : null,
                                      // Plastik & sedotan bisa disimpan sejak
                                      // Siap, sebelum pelanggannya datang.
                                      onPackaging: cashier && webHandover ? () => showPickupCompleteSheet(context, order) : null,
                                      // Ditinggal: tugas kasir (revisi 21 Nov),
                                      // hanya untuk pesanan Siap (revisi 8 Des,
                                      // P2). Pesanan web memakai Tidak diambil.
                                      onSkip: cashier && !web && order.status == kitchenStatusReady
                                          ? () => notifier.setStatus(order, kitchenStatusSkipped)
                                          : null,
                                      onNoShow: cashier && web && order.noShowDue(DateTime.now())
                                          ? () => confirmPickupNoShow(context, ref, order)
                                          : null,
                                      showNoShow: cashier && web,
                                      onFail: web && canFail ? () => showPickupFailDialog(context, ref, order) : null,
                                    );
                                  },
                                );
                              },
                            ),
                          ),
                  ),
                ],
              ),
      ),
    );
  }
}

/// Pilihan tampilan bila memegang dua tugas, atau nama tugas bila satu, ditambah
/// petunjuk tombol yang menjadi tugasnya.
class _ViewHeader extends StatelessWidget {
  final Set<KitchenView> views;
  final KitchenView view;
  final List<KitchenOrder> orders;
  final ValueChanged<KitchenView> onPick;

  /// Pesanan Ditinggal (revisi 21 Nov); dibuka dari tampilan kasir.
  final int skippedCount;
  final VoidCallback onShowSkipped;

  const _ViewHeader({
    required this.views,
    required this.view,
    required this.orders,
    required this.onPick,
    required this.skippedCount,
    required this.onShowSkipped,
  });

  @override
  Widget build(BuildContext context) {
    final hint = view == KitchenView.server
        ? 'Tekan Mulai Buat saat mulai membuat, lalu Siap saat pesanan jadi.'
        : 'Tekan Diserahkan begitu pesanan siap diberikan ke pelanggan.';
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (views.length > 1) ...[
            SegmentedButton<KitchenView>(
              showSelectedIcon: false,
              segments: [
                for (final v in views)
                  ButtonSegment(
                    value: v,
                    label: Text('${kitchenViewLabel(v)} (${kitchenViewPending(orders, v)})'),
                  ),
              ],
              selected: {view},
              onSelectionChanged: (s) => onPick(s.first),
            ),
            const SizedBox(height: 8),
          ] else
            Text(
              'Tugas hari ini: ${kitchenViewLabel(view)}',
              style: const TextStyle(fontWeight: FontWeight.w900, color: AppTheme.textPrimary),
            ),
          Text(hint, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
          if (view == KitchenView.cashier)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: onShowSkipped,
                icon: const Icon(Icons.person_off_outlined, size: 18),
                label: Text('Pesanan ditinggal ($skippedCount)'),
                style: TextButton.styleFrom(padding: EdgeInsets.zero, foregroundColor: AppTheme.danger),
              ),
            ),
        ],
      ),
    );
  }
}

/// Pesanan web Terjadwal (Tahap 8): sudah lunas, belum waktunya dibuat. Naik
/// sendiri ke antrean menjelang jam ambil, dengan alarm. Tertutup bawaan supaya
/// antrean tetap mendapat layar.
class _ScheduledSection extends StatefulWidget {
  final List<KitchenOrder> orders;
  final void Function(KitchenOrder)? onFail;
  const _ScheduledSection({required this.orders, this.onFail});

  @override
  State<_ScheduledSection> createState() => _ScheduledSectionState();
}

class _ScheduledSectionState extends State<_ScheduledSection> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final next = widget.orders.first;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Container(
        decoration: BoxDecoration(
          color: webPickupColor.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: webPickupColor.withValues(alpha: 0.4)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              borderRadius: BorderRadius.circular(14),
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(
                  children: [
                    const Icon(Icons.event_available, size: 20, color: webPickupColor),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Terjadwal (${widget.orders.length})',
                            style: const TextStyle(fontWeight: FontWeight.w900, color: AppTheme.textPrimary),
                          ),
                          Text(
                            'Berikutnya ${next.displayNumber} · ${pickupSubtitle(next)}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    Icon(_open ? Icons.expand_less : Icons.expand_more),
                  ],
                ),
              ),
            ),
            if (_open) ...[
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  'Pesanan web yang sudah dibayar. Naik ke antrean sendiri menjelang jam ambil, dengan bunyi alarm.',
                  style: TextStyle(fontSize: 11, color: AppTheme.textSecondary),
                ),
              ),
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(12, 6, 4, 8),
                  itemCount: widget.orders.length,
                  separatorBuilder: (_, _) => const Divider(height: 12),
                  itemBuilder: (context, i) {
                    final o = widget.orders[i];
                    return Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${o.displayNumber} · ${pickupSubtitle(o)}', style: const TextStyle(fontWeight: FontWeight.w800)),
                              Text(
                                o.items.map((it) => '${it.qty}× ${it.displayName}').join(', '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        if (widget.onFail != null)
                          PopupMenuButton<String>(
                            tooltip: 'Lainnya',
                            icon: const Icon(Icons.more_vert, size: 20),
                            onSelected: (_) => widget.onFail!(o),
                            itemBuilder: (_) => const [PopupMenuItem(value: 'fail', child: Text('Tidak bisa dibuat'))],
                          ),
                      ],
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

const _green = Color(0xFF16A34A);
const _amber = Color(0xFFD97706);

/// Warna kartu: makin dekat/lewat janji siap, makin mendesak.
///
/// Kalau pesanan punya `estimated_ready_at`, janji itulah acuannya. Tanpa
/// estimasi (produk belum diisi waktu pembuatan) dipakai ambang lama menunggu
/// seperti sebelumnya — bukan berarti pesanannya tepat waktu.
Color _urgencyColor(KitchenOrder order) {
  if (order.hasEstimate) {
    final remaining = -order.lateness;
    if (remaining.isNegative) return AppTheme.danger; // sudah lewat janji
    if (remaining.inMinutes < 3) return _amber;
    return _green;
  }
  final minutes = order.waiting.inMinutes;
  if (minutes < 3) return _green;
  if (minutes < 6) return _amber;
  return AppTheme.danger;
}

String _formatWaiting(Duration d) {
  if (d.isNegative) return '00:00';
  final m = d.inMinutes;
  final s = d.inSeconds % 60;
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
}

String _formatClock(DateTime t) =>
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

class _OrderCard extends StatelessWidget {
  final KitchenOrder order;

  /// False = kartu hanya dibaca: statusnya tugas tampilan lain.
  final bool canAdvance;
  final VoidCallback onAdvance;

  /// Label tombol utama bila berbeda dari alurnya (pesanan web: "Selesai").
  final String? actionLabel;

  /// Tandai Ditinggal (pelanggan pergi). Null = tidak ditawarkan.
  final VoidCallback? onSkip;

  /// Web Pickup: Tidak diambil. [showNoShow] menampilkan tombolnya; null
  /// [onNoShow] = belum lewat jam ambil (tombol mati).
  final bool showNoShow;
  final VoidCallback? onNoShow;

  /// Web Pickup: Tidak bisa dibuat. Null = tidak ditawarkan.
  final VoidCallback? onFail;

  /// Web Pickup: nota belum tercetak → Cetak nota (PU13).
  final VoidCallback? onPrint;

  /// Web Pickup Siap: pilih atau lihat plastik & sedotan yang tersimpan.
  final VoidCallback? onPackaging;

  const _OrderCard({
    required this.order,
    required this.canAdvance,
    required this.onAdvance,
    this.actionLabel,
    this.onSkip,
    this.showNoShow = false,
    this.onNoShow,
    this.onFail,
    this.onPrint,
    this.onPackaging,
  });

  @override
  Widget build(BuildContext context) {
    final urgency = _urgencyColor(order);
    final actionLabel = canAdvance ? (this.actionLabel ?? kitchenActionLabel(order.status)) : null;
    final web = order.isWebPickup;
    final pickupAt = order.pickup?.pickupAt;

    return Container(
      decoration: BoxDecoration(
        color: AppTheme.cardLight,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: urgency, width: 2),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: nomor invoice + timer tunggu.
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: urgency.withOpacity(0.10),
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(14),
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              order.displayNumber,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w900,
                                color: AppTheme.textPrimary,
                              ),
                            ),
                          ),
                          if (web) ...[const SizedBox(width: 6), const WebPickupBadge()],
                        ],
                      ),
                      if (order.displayCustomer.isNotEmpty)
                        Text(
                          order.displayCustomer,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: AppTheme.textSecondary,
                          ),
                        ),
                      // K9 (revisi 13 Des): pesanan jatah menyebut penerimanya.
                      if (order.recipientLine.isNotEmpty)
                        Text(
                          order.recipientLine,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: AppTheme.brandBlue,
                          ),
                        ),
                      // K10: jatah yang memakai kantong plastik diberi tanda.
                      if (order.allowanceWithBag) AllowanceBagMark(order: order),
                      // Janji siap yang tercetak di nota pelanggan. Tanpa
                      // estimasi baris ini tidak muncul sama sekali.
                      if (order.hasEstimate) _EstimateLine(order: order),
                      if (pickupAt != null)
                        Text(
                          'Diambil pukul ${kitchenClock(pickupAt)}',
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: webPickupColor),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      order.paidAt == null ? '--:--' : _formatWaiting(order.waiting),
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: urgency,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    _StatusChip(status: order.status, color: urgency),
                  ],
                ),
              ],
            ),
          ),

          // Daftar item.
          Expanded(
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              itemCount: order.items.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (context, i) => _ItemRow(item: order.items[i]),
            ),
          ),

          if (onPackaging != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
              child: PickupPackagingLine(order: order, onTap: onPackaging!),
            ),

          // Footer: aksi + metode bayar.
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
            child: Row(
              children: [
                if (order.paymentMethod.isNotEmpty && !web) ...[
                  Icon(
                    Icons.payments_outlined,
                    size: 14,
                    color: AppTheme.textSecondary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    order.paymentLabel,
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                // Deret tombol mengecil sendiri bila tak muat (HP 360 dp dengan
                // huruf besar, atau kartu leader yang memuat Tidak diambil + ⋮ +
                // Selesai), bukan meluber keluar kartu.
                Expanded(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerRight,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                        if (onPrint != null) ...[
                          TextButton.icon(
                            onPressed: onPrint,
                            icon: const Icon(Icons.print, size: 16),
                            label: const Text('Cetak nota', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                            style: TextButton.styleFrom(foregroundColor: AppTheme.danger, padding: const EdgeInsets.symmetric(horizontal: 8)),
                          ),
                          const SizedBox(width: 4),
                        ],
                        if (onSkip != null) ...[
                          TextButton(
                            onPressed: onSkip,
                            style: TextButton.styleFrom(foregroundColor: AppTheme.danger, padding: const EdgeInsets.symmetric(horizontal: 8)),
                            child: const Text('Ditinggal', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                          ),
                          const SizedBox(width: 4),
                        ],
                        if (showNoShow) ...[
                          TextButton(
                            onPressed: onNoShow,
                            style: TextButton.styleFrom(foregroundColor: AppTheme.danger, padding: const EdgeInsets.symmetric(horizontal: 8)),
                            child: const Text('Tidak diambil', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                          ),
                          const SizedBox(width: 2),
                        ],
                        if (onFail != null)
                          PopupMenuButton<String>(
                            tooltip: 'Lainnya',
                            icon: const Icon(Icons.more_vert, size: 20),
                            padding: EdgeInsets.zero,
                            onSelected: (_) => onFail!(),
                            itemBuilder: (_) => const [PopupMenuItem(value: 'fail', child: Text('Tidak bisa dibuat'))],
                          ),
                        if (actionLabel != null)
                          FilledButton(
                            onPressed: onAdvance,
                            style: FilledButton.styleFrom(
                              backgroundColor: urgency,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                              ),
                            ),
                            child: Text(
                              actionLabel,
                              style: const TextStyle(
                                fontWeight: FontWeight.w900,
                                fontSize: 13,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Baris "Target 17:27" di kartu; berubah jadi penanda telat begitu jam janji
/// terlewat. Hanya dirender bila pesanan punya `estimated_ready_at`.
class _EstimateLine extends StatelessWidget {
  final KitchenOrder order;
  const _EstimateLine({required this.order});

  @override
  Widget build(BuildContext context) {
    final late = order.isLate;
    final color = late ? AppTheme.danger : AppTheme.textSecondary;
    final clock = _formatClock(order.estimatedReadyAt!);
    final label = late
        ? 'Telat ${_formatWaiting(order.lateness)} • janji $clock'
        : 'Target $clock';

    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Row(
        children: [
          Icon(
            late ? Icons.warning_amber_rounded : Icons.schedule,
            size: 12,
            color: color,
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11,
                fontWeight: late ? FontWeight.w900 : FontWeight.w700,
                color: color,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemRow extends StatelessWidget {
  final KitchenOrderItem item;
  const _ItemRow({required this.item});

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            color: AppTheme.bgLight,
            border: Border.all(color: AppTheme.borderLight),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Text(
            '${item.qty}×',
            style: const TextStyle(
              fontWeight: FontWeight.w900,
              fontSize: 13,
              color: AppTheme.textPrimary,
            ),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                item.displayName,
                style: const TextStyle(
                  fontWeight: FontWeight.w800,
                  fontSize: 13,
                  color: AppTheme.textPrimary,
                ),
              ),
              if (item.toppings.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Wrap(
                    spacing: 4,
                    runSpacing: 4,
                    children: item.toppings
                        .map(
                          (t) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF3C7),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              t,
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF92400E),
                              ),
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusChip extends StatelessWidget {
  final String status;
  final Color color;
  const _StatusChip({required this.status, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: 2),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withOpacity(0.14),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        kitchenStatusLabel(status),
        style: TextStyle(
          fontSize: 10,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      ),
    );
  }
}

class _ConnectionBadge extends StatelessWidget {
  final bool connected;
  const _ConnectionBadge({required this.connected});

  @override
  Widget build(BuildContext context) {
    final color = connected ? const Color(0xFF16A34A) : AppTheme.danger;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 12),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 6),
          Text(
            connected ? 'Live' : 'Menyambung…',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w900,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Pengganti antrean bagi yang sedang izin keluar dan menyerahkan tugasnya.
class _HandedOverState extends StatelessWidget {
  final String to;
  const _HandedOverState({required this.to});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.directions_walk, size: 48, color: AppTheme.textSecondary),
            const SizedBox(height: 12),
            Text(
              to.isEmpty ? 'Tugasmu sedang dipegang rekan' : 'Tugasmu sedang dipegang $to',
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: AppTheme.textPrimary),
            ),
            const SizedBox(height: 6),
            const Text(
              'Kamu sedang izin keluar. Monitoring kembali ke sini begitu kamu ketuk "Saya sudah kembali" di tab Profil.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

/// Pemberitahuan bagi penerima serah tugas.
class _TakenDutyBanner extends StatelessWidget {
  final String label;
  const _TakenDutyBanner({required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEA580C).withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.swap_horiz, size: 20, color: Color(0xFFEA580C)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Kamu juga memegang tugas $label yang sedang izin keluar.',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTheme.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  final KitchenView view;
  final Future<void> Function() onRefresh;
  const _EmptyState({required this.view, required this.onRefresh});

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          const SizedBox(height: 120),
          const Icon(
            Icons.ramen_dining_outlined,
            size: 56,
            color: AppTheme.textSecondary,
          ),
          const SizedBox(height: 12),
          Center(
            child: Text(
              view == KitchenView.server ? 'Tidak ada pesanan yang perlu dibuat' : 'Belum ada pesanan',
              style: const TextStyle(
                fontWeight: FontWeight.w900,
                fontSize: 15,
                color: AppTheme.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: 6),
          const Center(
            child: Text(
              'Pesanan yang sudah dibayar akan muncul di sini otomatis.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppTheme.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}
