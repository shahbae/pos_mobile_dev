// Dompet komisi up-sell (revisi owner 12 Des).
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'package:pos_mobile/data/models/upsell_wallet_model.dart';
import 'package:pos_mobile/presentation/pages/payroll/upsell_wallet_page.dart';
import 'package:pos_mobile/presentation/providers/payroll_provider.dart';
import 'package:pos_mobile/theme/app_theme.dart';

Map<String, dynamic> _wallet({int balance = 55000, int pending = 0, List<Map<String, dynamic>> withdrawals = const []}) => {
      'balance': balance,
      'pending': pending,
      'available': balance - pending,
      'min_withdrawal': 20000,
      'can_withdraw': pending == 0 && balance >= 20000,
      'periods': [
        {'period': '2026-12', 'from': '2026-11-26', 'to': '2026-12-25', 'units': 10, 'amount': 30000},
        {'period': '2026-11', 'from': '2026-10-26', 'to': '2026-11-25', 'units': 5, 'amount': 25000},
      ],
      'withdrawals': withdrawals,
    };

Map<String, dynamic> _wd(String status, {String reason = '', int? payslip}) => {
      'id': 1,
      'amount': 40000,
      'status': status,
      'requested_at': '2026-12-19T08:00:00+07:00',
      'paid_at': status == 'paid' ? '2026-12-19T10:00:00+07:00' : null,
      'reason': reason,
      'payslip_id': payslip,
      'proof_url': null,
    };

Widget _host(Map<String, dynamic> json) => ProviderScope(
      overrides: [myUpsellWalletProvider.overrideWith((ref) async => UpsellWallet.fromJson(json))],
      child: MaterialApp(theme: AppTheme.lightTheme, home: const UpsellWalletPage()),
    );

Finder _rp(String digits) => find.textContaining(RegExp('Rp\\s?${digits.replaceAll('.', r'\.')}'));

ElevatedButton _button(WidgetTester t, String label) =>
    t.widget<ElevatedButton>(find.ancestor(of: find.text(label), matching: find.byType(ElevatedButton)));

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID', null);
    Intl.defaultLocale = 'id_ID';
  });

  Future<void> show(WidgetTester t, Map<String, dynamic> json) async {
    t.view.physicalSize = const Size(1080, 2340);
    t.view.devicePixelRatio = 3;
    addTearDown(t.view.reset);
    await t.pumpWidget(_host(json));
    await t.pumpAndSettle();
  }

  testWidgets('saldo, riwayat per periode, dan tombol Cairkan menyala', (t) async {
    await show(t, _wallet());
    expect(_rp('55.000'), findsOneWidget);
    expect(find.text('10 unit terjual'), findsOneWidget);
    expect(find.textContaining('26 Nov – 25 Desember 2026'), findsOneWidget);
    expect(find.text('Belum pernah mencairkan komisi.'), findsOneWidget);
    expect(_button(t, 'Cairkan').onPressed, isNotNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('di bawah minimal: Cairkan mati dan alasannya tertulis', (t) async {
    await show(t, _wallet(balance: 12000));
    expect(_button(t, 'Cairkan').onPressed, isNull);
    expect(find.textContaining('Saldo tidak hangus'), findsOneWidget);
  });

  testWidgets('menunggu: tidak bisa mengajukan lagi, bisa dibatalkan', (t) async {
    await show(t, _wallet(pending: 40000, withdrawals: [_wd('pending')]));
    expect(_button(t, 'Cairkan').onPressed, isNull);
    expect(find.text('Menunggu finance'), findsOneWidget);
    expect(find.text('Batalkan'), findsOneWidget);
  });

  testWidgets('ditolak menampilkan alasan; lewat slip terakhir diberi label sendiri', (t) async {
    await show(t, _wallet(withdrawals: [_wd('rejected', reason: 'rekening kosong'), _wd('paid', reason: 'Dibayar lewat slip gaji 27 Des 2026', payslip: 9)]));
    expect(find.text('Alasan ditolak: rekening kosong'), findsOneWidget);
    expect(find.text('Masuk slip gaji'), findsOneWidget);
    expect(find.text('Batalkan'), findsNothing);
  });

  testWidgets('isian nominal: minimal, melebihi saldo, dan Semua', (t) async {
    await show(t, _wallet());
    await t.tap(find.text('Cairkan'));
    await t.pumpAndSettle();
    expect(_button(t, 'Ajukan pencairan').onPressed, isNull);
    await t.enterText(find.byType(TextField), '19999');
    await t.pump();
    expect(find.textContaining('Minimal Rp'), findsOneWidget);
    expect(_button(t, 'Ajukan pencairan').onPressed, isNull);
    await t.enterText(find.byType(TextField), '55001');
    await t.pump();
    expect(find.textContaining('Saldo hanya'), findsOneWidget);
    await t.tap(find.text('Semua'));
    await t.pump();
    expect(find.text('55.000'), findsOneWidget);
    expect(_button(t, 'Ajukan pencairan').onPressed, isNotNull);
    expect(t.takeException(), isNull);
  });
}
