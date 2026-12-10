import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:pos_mobile/data/models/overtime_model.dart';
import 'package:pos_mobile/presentation/pages/attendance/overtime_page.dart';
import 'package:pos_mobile/theme/app_theme.dart';

// Revisi owner 8 Des, langkah 1.5 (T3): lembur Siaga — absen masuk baru
// terbuka sesudah SPV menekan Panggil.

String _today() {
  final n = DateTime.now();
  return '${n.year}-${n.month.toString().padLeft(2, '0')}-${n.day.toString().padLeft(2, '0')}';
}

ScheduledOvertime _ot({String? calledAt}) => ScheduledOvertime.fromJson({
      'id': 5,
      'date': _today(),
      'start_time': '22:00',
      'end_time': '23:59',
      'status': 'scheduled',
      'standby': true,
      'called_at': calledAt,
      'home': {'type': 'branch', 'id': 12, 'name': 'JUNTIKEBON'},
      'location': {'type': 'branch', 'id': 12, 'name': 'JUNTIKEBON'},
    });

Future<void> _pump(WidgetTester tester, ScheduledOvertime ot, VoidCallback onCheckIn) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(
    theme: AppTheme.lightTheme,
    home: Scaffold(body: SingleChildScrollView(child: OvertimeCard(ot: ot, onCheckIn: onCheckIn))),
  ));
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(() async => initializeDateFormatting('id_ID', null));

  test('model: siaga belum dipanggil vs sudah dipanggil', () {
    final waiting = _ot();
    expect([waiting.standby, waiting.waitingCall, waiting.statusLabel], [true, true, 'Siaga']);
    final called = _ot(calledAt: '2026-12-10T22:05:00+07:00');
    expect([called.waitingCall, called.statusLabel, called.calledAt != null], [false, 'Dipanggil', true]);
    final normal = ScheduledOvertime.fromJson({'id': 1, 'date': _today(), 'start_time': '16:00', 'end_time': '18:00', 'status': 'scheduled', 'home': {}, 'location': {}});
    expect([normal.standby, normal.waitingCall, normal.statusLabel], [false, false, 'Terjadwal']);
  });

  testWidgets('kartu siaga: belum dipanggil = tanpa tombol masuk ulang', (tester) async {
    var taps = 0;
    await _pump(tester, _ot(), () => taps++);
    expect(find.byKey(const ValueKey('standby-waiting')), findsOneWidget);
    expect(find.text('Masuk ulang lembur'), findsNothing);
    expect(find.textContaining('Siaga 22.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('kartu siaga: sudah dipanggil = tombol masuk ulang terbuka', (tester) async {
    var taps = 0;
    await _pump(tester, _ot(calledAt: '2026-12-10T22:05:00+07:00'), () => taps++);
    expect(find.byKey(const ValueKey('standby-waiting')), findsNothing);
    expect(find.textContaining('Dipanggil'), findsWidgets);
    await tester.tap(find.text('Masuk ulang lembur'));
    expect(taps, 1);
  });
}
