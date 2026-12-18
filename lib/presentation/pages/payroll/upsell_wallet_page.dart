import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:pos_mobile/core/utils/currency_input_formatter.dart';
import 'package:pos_mobile/data/models/upsell_wallet_model.dart';
import 'package:pos_mobile/presentation/pages/payroll/payroll_widgets.dart';
import 'package:pos_mobile/presentation/providers/payroll_provider.dart';
import 'package:pos_mobile/presentation/widgets/confirm_dialog.dart';
import 'package:pos_mobile/presentation/widgets/sdm_widgets.dart';
import 'package:pos_mobile/theme/app_theme.dart';
import 'package:pos_mobile/utils/currency.dart';

/// Dompet komisi up-sell (revisi owner 12 Des): saldo menumpuk lintas periode
/// dan tidak hangus. Pencairan diajukan di sini, finance yang mentransfer.
class UpsellWalletPage extends ConsumerStatefulWidget {
  const UpsellWalletPage({super.key});

  @override
  ConsumerState<UpsellWalletPage> createState() => _UpsellWalletPageState();
}

class _UpsellWalletPageState extends ConsumerState<UpsellWalletPage> {
  bool _busy = false;

  void _snack(String msg, {bool error = false}) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(msg),
      backgroundColor: error ? AppTheme.danger : AppTheme.brandBlue,
    ));
  }

  Future<void> _withdraw(UpsellWallet wallet) async {
    final amount = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _WithdrawSheet(wallet: wallet),
    );
    if (amount == null || !mounted) return;
    await _run(
      () => ref.read(payrollRepositoryProvider).requestUpsellWithdrawal(amount),
      'Pencairan ${formatRupiah(amount)} diajukan ke finance.',
    );
  }

  Future<void> _cancel(UpsellWithdrawal w) async {
    final yakin = await confirmAction(
      context,
      title: 'Batalkan pencairan?',
      message: '${formatRupiah(w.amount)} kembali ke saldo dan bisa diajukan lagi.',
      confirmLabel: 'Ya, batalkan',
      danger: true,
    );
    if (!yakin || !mounted) return;
    await _run(() => ref.read(payrollRepositoryProvider).cancelUpsellWithdrawal(w.id), 'Pencairan dibatalkan.');
  }

  Future<void> _run(Future<Object?> Function() action, String done) async {
    setState(() => _busy = true);
    try {
      await action();
      if (!mounted) return;
      _snack(done);
    } catch (e) {
      if (!mounted) return;
      _snack('$e', error: true);
    } finally {
      if (mounted) {
        // Gagal pun dimuat ulang: saldo atau statusnya mungkin baru berubah.
        ref.invalidate(myUpsellWalletProvider);
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(myUpsellWalletProvider);
    final bottomInset = MediaQuery.of(context).padding.bottom;
    return Scaffold(
      backgroundColor: AppTheme.bgLight,
      appBar: AppBar(title: const Text('Dompet Komisi'), centerTitle: true),
      body: Stack(
        children: [
          RefreshIndicator(
            onRefresh: () async => ref.invalidate(myUpsellWalletProvider),
            child: async.when(
              loading: SdmStateView.loading,
              error: (e, _) => SdmStateView(
                icon: Icons.error_outline,
                message: '$e',
                onRetry: () => ref.invalidate(myUpsellWalletProvider),
              ),
              data: (w) => ListView(
                padding: EdgeInsets.fromLTRB(20, 20, 20, 32 + bottomInset),
                children: [
                  _BalanceCard(wallet: w, onWithdraw: _busy || !w.canWithdraw ? null : () => _withdraw(w)),
                  const SizedBox(height: 24),
                  const _Title('Pencairan'),
                  if (w.withdrawals.isEmpty)
                    const _Nothing('Belum pernah mencairkan komisi.')
                  else
                    for (final x in w.withdrawals) ...[
                      _WithdrawalCard(item: x, onCancel: _busy || !x.pending ? null : () => _cancel(x)),
                      const SizedBox(height: 10),
                    ],
                  const SizedBox(height: 14),
                  const _Title('Komisi per periode'),
                  if (w.periods.isEmpty)
                    const _Nothing('Belum ada komisi. Jual menu bertanda 🔥 untuk mulai mengisi dompet.')
                  else
                    SdmCard(
                      child: Column(
                        children: [
                          for (final (i, p) in w.periods.indexed) ...[
                            if (i > 0) const Divider(height: 20),
                            _PeriodRow(period: p),
                          ],
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (_busy)
            const Positioned.fill(
              child: ColoredBox(color: Colors.black26, child: Center(child: CircularProgressIndicator())),
            ),
        ],
      ),
    );
  }
}

class _Title extends StatelessWidget {
  final String text;
  const _Title(this.text);

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: AppTheme.textPrimary)),
      );
}

class _Nothing extends StatelessWidget {
  final String text;
  const _Nothing(this.text);

  @override
  Widget build(BuildContext context) =>
      SdmCard(child: Text(text, style: const TextStyle(color: AppTheme.textSecondary)));
}

class _BalanceCard extends StatelessWidget {
  final UpsellWallet wallet;
  final VoidCallback? onWithdraw;
  const _BalanceCard({required this.wallet, this.onWithdraw});

  @override
  Widget build(BuildContext context) {
    final w = wallet;
    final String info;
    if (w.pending > 0) {
      info = '${formatRupiah(w.pending)} sedang menunggu ditransfer finance.';
    } else if (w.available < w.minWithdrawal) {
      info = 'Bisa dicairkan mulai ${formatRupiah(w.minWithdrawal)}. Saldo tidak hangus.';
    } else {
      info = 'Bisa dicairkan kapan saja, minimal ${formatRupiah(w.minWithdrawal)}.';
    }
    return SdmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('🔥 Saldo komisi up-sell',
              style: TextStyle(fontWeight: FontWeight.w700, color: AppTheme.textSecondary)),
          const SizedBox(height: 6),
          Text(formatRupiah(w.balance),
              style: TextStyle(
                  fontSize: 30,
                  fontWeight: FontWeight.w900,
                  color: w.balance < 0 ? AppTheme.danger : AppTheme.brandGreenDark)),
          const SizedBox(height: 6),
          Text(info, style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
          const SizedBox(height: 14),
          ElevatedButton(onPressed: onWithdraw, child: const Text('Cairkan')),
        ],
      ),
    );
  }
}

class _WithdrawalCard extends StatelessWidget {
  final UpsellWithdrawal item;
  final VoidCallback? onCancel;
  const _WithdrawalCard({required this.item, this.onCancel});

  @override
  Widget build(BuildContext context) {
    final w = item;
    final color = switch (w.status) {
      'pending' => const Color(0xFFD97706),
      'paid' => AppTheme.brandGreenDark,
      'rejected' => AppTheme.danger,
      _ => AppTheme.textSecondary,
    };
    return SdmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(formatRupiah(w.amount),
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: AppTheme.textPrimary)),
              ),
              SdmPill(w.statusLabel, color: color),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            w.status == 'paid'
                ? '${w.viaPayslip ? 'Dibayar' : 'Ditransfer'} ${payrollDateTime(w.paidAt)}'
                : 'Diajukan ${payrollDateTime(w.requestedAt)}',
            style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary),
          ),
          if (w.reason.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              w.status == 'rejected' ? 'Alasan ditolak: ${w.reason}' : w.reason,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: w.status == 'rejected' ? FontWeight.w700 : FontWeight.w400,
                color: w.status == 'rejected' ? AppTheme.danger : AppTheme.textSecondary,
              ),
            ),
          ],
          if (w.proofUrl != null || onCancel != null)
            Align(
              alignment: Alignment.centerRight,
              child: onCancel != null
                  ? TextButton(
                      onPressed: onCancel,
                      style: TextButton.styleFrom(foregroundColor: AppTheme.danger),
                      child: const Text('Batalkan'),
                    )
                  : TextButton(
                      onPressed: () => launchUrl(Uri.parse(w.proofUrl!), mode: LaunchMode.externalApplication),
                      child: const Text('Lihat bukti transfer'),
                    ),
            ),
        ],
      ),
    );
  }
}

class _PeriodRow extends StatelessWidget {
  final UpsellWalletPeriod period;
  const _PeriodRow({required this.period});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(periodRange(period.from, period.to),
                  style: const TextStyle(fontWeight: FontWeight.w700, color: AppTheme.textPrimary)),
              Text('${period.units} unit terjual', style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
            ],
          ),
        ),
        Text(formatRupiah(period.amount),
            style: const TextStyle(fontWeight: FontWeight.w900, color: AppTheme.textPrimary)),
      ],
    );
  }
}

class _WithdrawSheet extends StatefulWidget {
  final UpsellWallet wallet;
  const _WithdrawSheet({required this.wallet});

  @override
  State<_WithdrawSheet> createState() => _WithdrawSheetState();
}

class _WithdrawSheetState extends State<_WithdrawSheet> {
  final _amount = TextEditingController();

  @override
  void dispose() {
    _amount.dispose();
    super.dispose();
  }

  int get _value => int.tryParse(_amount.text.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;

  String? get _problem {
    final w = widget.wallet;
    if (_value == 0) return null;
    if (_value < w.minWithdrawal) return 'Minimal ${formatRupiah(w.minWithdrawal)}';
    if (_value > w.available) return 'Saldo hanya ${formatRupiah(w.available)}';
    return null;
  }

  void _all() {
    final text = CurrencyInputFormatter().formatEditUpdate(
      TextEditingValue.empty,
      TextEditingValue(text: '${widget.wallet.available}'),
    );
    setState(() => _amount.value = text);
  }

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.of(context).viewInsets.bottom;
    final ready = _value > 0 && _problem == null;
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + inset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Cairkan komisi',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: AppTheme.textPrimary)),
            const SizedBox(height: 4),
            Text('Saldo ${formatRupiah(widget.wallet.available)}. Finance mentransfer ke rekening di Data diri.',
                style: const TextStyle(fontSize: 12.5, color: AppTheme.textSecondary)),
            const SizedBox(height: 12),
            TextField(
              controller: _amount,
              autofocus: true,
              keyboardType: TextInputType.number,
              inputFormatters: [CurrencyInputFormatter()],
              decoration: InputDecoration(
                labelText: 'Nominal',
                prefixText: 'Rp ',
                errorText: _problem,
                suffixIcon: TextButton(onPressed: _all, child: const Text('Semua')),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            ElevatedButton(
              onPressed: ready ? () => Navigator.pop(context, _value) : null,
              child: const Text('Ajukan pencairan'),
            ),
          ],
        ),
      ),
    );
  }
}
