import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:pos_mobile/data/models/overtime_model.dart';
import 'package:pos_mobile/data/models/schedule_model.dart';
import 'package:pos_mobile/presentation/pages/schedules/my_schedule_page.dart';
import 'package:pos_mobile/presentation/providers/attendance_provider.dart';
import 'package:pos_mobile/theme/app_theme.dart';

/// Revisi owner 12 Des 2026: Siaga dan Lembur tampil di kartu harinya di
/// Jadwal Saya, termasuk di hari Libur.

String _day(int plus) => DateFormat('yyyy-MM-dd').format(DateTime.now().add(Duration(days: plus)));

MyScheduleEntry _entry(int id, String date, {required String code, required String kind}) => MyScheduleEntry.fromJson({
  'id': id,
  'date': date,
  'duty': kind == 'work' ? 'server' : null,
  'shift_code': {
    'id': id,
    'name': code,
    'short_name': code,
    'kind': kind,
    if (kind == 'work') 'start_time': '15:00',
    if (kind == 'work') 'end_time': '23:00',
  },
  'location': {'type': 'branch', 'id': 8, 'name': 'JUNTIKEDOKAN'},
});

ScheduledOvertime _ot(int id, String date, {required bool standby, String? place}) => ScheduledOvertime.fromJson({
  'id': id,
  'date': date,
  'home': {'type': 'branch', 'id': 8, 'name': 'JUNTIKEDOKAN'},
  'location': {'type': 'branch', 'id': place == null ? 8 : 7, 'name': place ?? 'JUNTIKEDOKAN'},
  'cross_location': place != null,
  'start_time': '17:00',
  'end_time': '23:00',
  'status': 'scheduled',
  'standby': standby,
  'hours': 0,
});

void main() {
  setUpAll(() async {
    await initializeDateFormatting('id_ID');
  });

  testWidgets('Jadwal Saya: Siaga di hari Libur dan Lembur di hari kerja tampil di kartunya', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final kerja = _day(1), libur = _day(2), polos = _day(3);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          mySchedulesProvider.overrideWith(
            (ref) async => [
              _entry(1, kerja, code: 'Shift 2', kind: 'work'),
              _entry(2, libur, code: 'Libur', kind: 'leave'),
              _entry(3, polos, code: 'Shift 2', kind: 'work'),
            ],
          ),
          myOvertimesProvider.overrideWith(
            (ref) async => [_ot(10, kerja, standby: false, place: 'KARANGAMPEL'), _ot(11, libur, standby: true)],
          ),
        ],
        child: MaterialApp(theme: AppTheme.lightTheme, home: const MySchedulePage()),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final siaga = find.byKey(const ValueKey('jadwal-lembur-11'));
    await tester.scrollUntilVisible(siaga, 200);
    expect(find.descendant(of: siaga, matching: find.text('Siaga · 17.00–23.00')), findsOneWidget);
    expect(find.descendant(of: siaga, matching: find.text('Bersiap di rumah, datang bila dipanggil')), findsOneWidget);

    final lembur = find.byKey(const ValueKey('jadwal-lembur-10'));
    await tester.scrollUntilVisible(lembur, -200);
    expect(find.descendant(of: lembur, matching: find.text('Lembur · 17.00–23.00')), findsOneWidget);
    expect(find.descendant(of: lembur, matching: find.text('KARANGAMPEL')), findsOneWidget);

    // Hari tanpa lembur tidak mendapat baris lembur.
    expect(find.byKey(const ValueKey('jadwal-lembur-12')), findsNothing);
    expect(find.textContaining('Siaga ·'), findsOneWidget);
    expect(find.textContaining('Lembur ·'), findsOneWidget);
  });
}
