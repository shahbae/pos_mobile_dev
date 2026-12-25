import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/models/plastic_model.dart';
import 'package:pos_mobile/data/models/sedotan_model.dart';
import 'package:pos_mobile/data/repositories/kitchen_repository.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';
import 'package:pos_mobile/presentation/providers/kitchen_provider.dart';
import 'package:pos_mobile/presentation/providers/plastic_provider.dart';
import 'package:pos_mobile/presentation/providers/sedotan_provider.dart';
import 'package:pos_mobile/theme/app_theme.dart';

// Tombol pesanan Web Pickup di monitoring (Tahap 8). Kontrak: be-pos
// docs/api-web-pickup-fe.md bagian 5–6.

/// Warna penanda pesanan web, sama di kartu, pita, dan daftar Terjadwal.
const webPickupColor = Color(0xFF0284C7);

/// Label "WEB PICKUP" kecil di kartu pesanan web.
class WebPickupBadge extends StatelessWidget {
  const WebPickupBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: webPickupColor, borderRadius: BorderRadius.circular(6)),
      child: const Text(
        'WEB PICKUP',
        style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.4),
      ),
    );
  }
}

/// "Rina · ambil 12.49" untuk pesanan web.
String pickupSubtitle(KitchenOrder o) {
  final at = o.pickup?.pickupAt;
  return [if (o.displayCustomer.isNotEmpty) o.displayCustomer, if (at != null) 'ambil ${kitchenClock(at)}'].join(' · ');
}

// ── Selesai ──────────────────────────────────────────────────────────────────

enum _PackagingAction { save, complete }

/// Lembar plastik & sedotan pesanan web yang Siap, dengan dua tombol:
/// **Serahkan ke pelanggan** (selesai) dan **Simpan dulu** (pelanggannya belum
/// datang; pesanan tetap di Monitoring). Kantong mulai 0 (cup dan sealer sudah
/// terpotong saat pesanan dibuat) dan sedotan terisi otomatis seperti checkout
/// kasir; yang pernah disimpan terisi lagi. Mengembalikan true bila pesanan
/// selesai.
Future<bool> showPickupCompleteSheet(BuildContext context, KitchenOrder order) async {
  final done = await showModalBottomSheet<_PackagingAction>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _CompleteSheet(order: order),
  );
  if (done != null && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            done == _PackagingAction.complete
                ? '${order.displayNumber} diserahkan'
                : 'Plastik & sedotan ${order.displayNumber} tersimpan. Tekan Selesai saat pelanggan datang.',
          ),
        ),
      );
  }
  return done == _PackagingAction.complete;
}

class _CompleteSheet extends ConsumerStatefulWidget {
  final KitchenOrder order;
  const _CompleteSheet({required this.order});

  @override
  ConsumerState<_CompleteSheet> createState() => _CompleteSheetState();
}

class _CompleteSheetState extends ConsumerState<_CompleteSheet> {
  late final Map<int, int> _bags = {...?widget.order.pickup?.packaging?.plasticQty};
  late Map<int, int>? _straws = widget.order.pickup?.packaging?.sedotanQty;
  _PackagingAction? _busy;
  String? _error;

  Map<int, int> _strawsFor(List<Sedotan> all) => _straws ??= {for (final s in all) s.id: pickupSedotanAutoQty(widget.order, s.autoFor)};

  Future<void> _submit(_PackagingAction action) async {
    setState(() {
      _busy = action;
      _error = null;
    });
    final notifier = ref.read(kitchenDisplayProvider.notifier);
    final straws = _straws ?? const <int, int>{};
    final err = action == _PackagingAction.complete
        ? await notifier.completePickup(widget.order, plastics: _bags, sedotans: straws)
        : await notifier.savePickupPackaging(widget.order, plastics: _bags, sedotans: straws);
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context, action);
      return;
    }
    setState(() {
      _busy = null;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.order;
    final plastics = ref.watch(plasticListProvider);
    final sedotans = ref.watch(sedotanListProvider);
    final ready = _busy == null && !plastics.isLoading && !sedotans.isLoading;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Wrap, bukan Row: di HP 360 dp judul + label meluber.
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Plastik & sedotan · ${o.displayNumber}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
                      const WebPickupBadge(),
                    ],
                  ),
                  Text(pickupSubtitle(o), style: const TextStyle(color: AppTheme.textSecondary)),
                ],
              ),
            ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                children: [
                  for (final it in o.items) Text('${it.qty}× ${it.displayName}${it.toppings.isEmpty ? '' : ' + ${it.toppings.join(', ')}'}'),
                  const SizedBox(height: 12),
                  const _SectionTitle('Kantong bawa pulang', 'Cup dan sealer sudah terpotong otomatis; cukup pilih kantongnya.'),
                  plastics.when(
                    data: (all) {
                      final bags = all.where((p) => p.isPickedManually).toList();
                      if (bags.isEmpty) return const _Muted('Tidak ada kantong aktif.');
                      return Column(
                        children: [for (final p in bags) _QtyRow(label: p.name, value: _bags[p.id] ?? 0, onChanged: (v) => setState(() => _bags[p.id] = v))],
                      );
                    },
                    loading: () => const _Loading(),
                    error: (_, _) => _Retry('Gagal memuat kantong', () => ref.invalidate(plasticListProvider)),
                  ),
                  const SizedBox(height: 12),
                  const _SectionTitle('Sedotan', 'Terisi otomatis: besar untuk gelas bertopping, kecil untuk yang tanpa topping.'),
                  sedotans.when(
                    data: (all) {
                      if (all.isEmpty) return const _Muted('Tidak ada sedotan aktif.');
                      final straws = _strawsFor(all);
                      return Column(
                        children: [for (final s in all) _QtyRow(label: s.name, value: straws[s.id] ?? 0, onChanged: (v) => setState(() => straws[s.id] = v))],
                      );
                    },
                    loading: () => const _Loading(),
                    error: (_, _) => _Retry('Gagal memuat sedotan', () => ref.invalidate(sedotanListProvider)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        _error!,
                        style: const TextStyle(color: AppTheme.danger, fontWeight: FontWeight.w700),
                      ),
                    ),
                  FilledButton(
                    onPressed: ready ? () => _submit(_PackagingAction.complete) : null,
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF16A34A), minimumSize: const Size(0, 48)),
                    child: _busy == _PackagingAction.complete
                        ? const _ButtonSpinner(Colors.white)
                        : const Text('Serahkan ke pelanggan', style: TextStyle(fontWeight: FontWeight.w900)),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    onPressed: ready ? () => _submit(_PackagingAction.save) : null,
                    style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                    child: _busy == _PackagingAction.save
                        ? const _ButtonSpinner(webPickupColor)
                        : const Text('Simpan dulu, pelanggan belum datang', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ButtonSpinner extends StatelessWidget {
  final Color color;
  const _ButtonSpinner(this.color);

  @override
  Widget build(BuildContext context) => SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: color));
}

/// Baris plastik & sedotan di kartu pesanan web yang Siap: ajakan memilih, atau
/// yang sudah disimpan. Ketuk untuk membuka lembarnya.
class PickupPackagingLine extends StatelessWidget {
  final KitchenOrder order;
  final VoidCallback onTap;
  const PickupPackagingLine({super.key, required this.order, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final saved = order.pickup?.packaging;
    final color = saved == null ? webPickupColor : const Color(0xFF15803D);
    return Material(
      color: color.withOpacity(0.08),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(
            children: [
              Icon(saved == null ? Icons.shopping_bag_outlined : Icons.check_circle, size: 16, color: color),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  saved?.label ?? 'Pilih plastik & sedotan',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color),
                ),
              ),
              Icon(saved == null ? Icons.chevron_right : Icons.edit_outlined, size: 16, color: color),
            ],
          ),
        ),
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String title;
  final String hint;
  const _SectionTitle(this.title, this.hint);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontWeight: FontWeight.w900)),
          Text(hint, style: const TextStyle(fontSize: 12, color: AppTheme.textSecondary)),
        ],
      ),
    );
  }
}

class _QtyRow extends StatelessWidget {
  final String label;
  final int value;
  final ValueChanged<int> onChanged;
  const _QtyRow({required this.label, required this.value, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        ),
        IconButton(tooltip: 'Kurangi $label', onPressed: value > 0 ? () => onChanged(value - 1) : null, icon: const Icon(Icons.remove_circle_outline)),
        SizedBox(
          width: 28,
          child: Text(
            '$value',
            textAlign: TextAlign.center,
            style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16),
          ),
        ),
        IconButton(tooltip: 'Tambah $label', onPressed: () => onChanged(value + 1), icon: const Icon(Icons.add_circle_outline)),
      ],
    );
  }
}

class _Muted extends StatelessWidget {
  final String text;
  const _Muted(this.text);
  @override
  Widget build(BuildContext context) => Text(text, style: const TextStyle(color: AppTheme.textSecondary));
}

class _Loading extends StatelessWidget {
  const _Loading();
  @override
  Widget build(BuildContext context) => const Padding(
    padding: EdgeInsets.all(8),
    child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
  );
}

class _Retry extends StatelessWidget {
  final String text;
  final VoidCallback onRetry;
  const _Retry(this.text, this.onRetry);
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(
        child: Text(text, style: const TextStyle(color: AppTheme.danger)),
      ),
      TextButton(onPressed: onRetry, child: const Text('Coba lagi')),
    ],
  );
}

// ── Tidak diambil ────────────────────────────────────────────────────────────

/// Konfirmasi Tidak diambil. Tombolnya baru aktif sesudah jam ambil lewat.
Future<void> confirmPickupNoShow(BuildContext context, WidgetRef ref, KitchenOrder order) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text('${order.displayNumber} tidak diambil?'),
      content: const Text('Pelanggan tidak datang. Pesanan keluar dari monitoring, pembayaran tetap tercatat, dan stok tidak dikembalikan.'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
          child: const Text('Tidak diambil'),
        ),
      ],
    ),
  );
  if (ok != true) return;
  final err = await ref.read(kitchenDisplayProvider.notifier).markPickupNoShow(order);
  if (!context.mounted) return;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(err ?? '${order.displayNumber} ditandai tidak diambil'), backgroundColor: err == null ? null : AppTheme.danger));
}

// ── Tidak bisa dibuat ────────────────────────────────────────────────────────

/// Tidak bisa dibuat (owner, SPV, leader, dan yang bertugas kasir). Omzetnya
/// keluar dari laporan dan uangnya dikembalikan Finance.
Future<void> showPickupFailDialog(BuildContext context, WidgetRef ref, KitchenOrder order) async {
  final failed = await showDialog<bool>(
    context: context,
    builder: (_) => _FailDialog(order: order),
  );
  if (failed == true && context.mounted) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('${order.displayNumber} ditandai tidak bisa dibuat; uangnya dikembalikan Finance')));
  }
}

class _FailDialog extends ConsumerStatefulWidget {
  final KitchenOrder order;
  const _FailDialog({required this.order});

  @override
  ConsumerState<_FailDialog> createState() => _FailDialogState();
}

class _FailDialogState extends ConsumerState<_FailDialog> {
  final _reason = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final err = await ref.read(kitchenDisplayProvider.notifier).markPickupFailed(widget.order, _reason.text.trim());
    if (!mounted) return;
    if (err == null) {
      Navigator.pop(context, true);
      return;
    }
    setState(() {
      _busy = false;
      _error = err;
    });
  }

  @override
  Widget build(BuildContext context) {
    final valid = _reason.text.trim().length >= 3;
    return AlertDialog(
      title: Text('Tidak bisa dibuat · ${widget.order.displayNumber}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'Untuk pesanan yang sudah dibayar tetapi tidak bisa dibuat. Omzetnya langsung keluar dari laporan dan pesanan masuk daftar refund Finance. '
            'Stok dikembalikan bila belum mulai dibuat.',
            style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _reason,
            maxLength: 255,
            autofocus: true,
            decoration: const InputDecoration(labelText: 'Alasan', hintText: 'mis. listrik mati'),
            onChanged: (_) => setState(() {}),
          ),
          if (_error != null)
            Text(
              _error!,
              style: const TextStyle(color: AppTheme.danger, fontWeight: FontWeight.w700),
            ),
        ],
      ),
      actions: [
        TextButton(onPressed: _busy ? null : () => Navigator.pop(context, false), child: const Text('Batal')),
        FilledButton(
          onPressed: _busy || !valid ? null : _submit,
          style: FilledButton.styleFrom(backgroundColor: AppTheme.danger),
          child: const Text('Tandai'),
        ),
      ],
    );
  }
}

// ── Tutup Shift ──────────────────────────────────────────────────────────────

/// Peringatan sebelum Tutup Shift: pesanan web yang belum diambil TIDAK disapu
/// (tetap tampil untuk shift berikutnya). Tidak menahan; galat diabaikan.
Future<void> remindOpenWebOrders(BuildContext context, WidgetRef ref) async {
  List<KitchenOrder> web;
  try {
    final all = await ref.read(kitchenRepositoryProvider).listActive(branchId: ref.read(authProvider).branchId, withSkipped: true, withScheduled: true);
    web = all.where((o) => o.isWebPickup).toList();
  } catch (_) {
    return;
  }
  if (web.isEmpty || !context.mounted) return;
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Pesanan web belum diambil'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Masih ada ${web.length} pesanan web belum diambil:'),
          const SizedBox(height: 8),
          for (final o in web.take(5))
            Text('• ${o.displayNumber} · ${pickupSubtitle(o)} · ${kitchenStatusLabel(o.status)}', style: const TextStyle(fontWeight: FontWeight.w700)),
          if (web.length > 5) Text('… dan ${web.length - 5} lainnya'),
          const SizedBox(height: 8),
          const Text(
            'Pesanan ini tetap tampil di Monitoring untuk shift berikutnya, jadi shift tetap bisa ditutup.',
            style: TextStyle(fontSize: 13, color: AppTheme.textSecondary),
          ),
        ],
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Lanjut tutup shift'))],
    ),
  );
}
