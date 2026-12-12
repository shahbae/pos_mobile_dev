import 'package:flutter/material.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';
import 'package:pos_mobile/data/models/my_day_model.dart';
import 'package:pos_mobile/data/models/overtime_model.dart';
import 'package:pos_mobile/data/models/schedule_model.dart';
import 'package:pos_mobile/presentation/pages/attendance/attendance_page.dart';
import 'package:pos_mobile/presentation/pages/schedules/my_schedule_page.dart';
import 'package:pos_mobile/presentation/providers/attendance_provider.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';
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

class _FixedAuth extends StateNotifier<AuthState> implements AuthNotifier {
  _FixedAuth(super.state);
  @override
  Future<bool> refreshSession() async => false;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Absen hari ini dengan pulang berfoto, pulang otomatis tanpa foto, atau belum pulang.
MyDay _dayWith({String? checkOut, String? checkOutPhoto, String? checkOutStatus}) => MyDay.fromJson({
      'date': '2026-12-12',
      'now': '2026-12-12T21:00:00+07:00',
      'checkin_open_minutes': 20,
      'shifts': const [],
      'attendances': [
        {
          'id': 1818,
          'user_id': 2,
          'warehouse_id': 1,
          'attendance_date': '2026-12-12',
          'shift': 'middle',
          'check_in_at': '2026-12-12T11:01:19+07:00',
          'check_in_status': 'valid',
          'check_in_photo_url': 'http://localhost/uploads/masuk.jpg',
          if (checkOut != null) 'check_out_at': checkOut,
          if (checkOutPhoto != null) 'check_out_photo_url': checkOutPhoto,
          if (checkOutStatus != null) 'check_out_status': checkOutStatus,
          'late_minutes': 1,
          'checkout_past_limit': false,
          'overtime': null,
        },
      ],
      'open_attendance_id': checkOut == null ? 1818 : null,
      'has_next_shift': false,
    }, receivedAt: DateTime.now());

Future<void> _pumpAttendance(WidgetTester tester, MyDay day) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authProvider.overrideWith((ref) => _FixedAuth(
          const AuthState(status: AuthStatus.authenticated, role: 'karyawan', roles: ['karyawan'], branchId: 2))),
      myDayProvider.overrideWith((ref) async => day),
      onDutyProvider.overrideWith((ref, _) async => const []),
      myOvertimesProvider.overrideWith((ref) async => const <ScheduledOvertime>[]),
    ],
    child: MaterialApp(theme: AppTheme.lightTheme, home: const AttendancePage()),
  ));
  await tester.pumpAndSettle();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await dotenv.load(fileName: '.env', isOptional: true, mergeWith: {'API_BASE_URL': 'http://localhost'});
    await initializeDateFormatting('id_ID');
  });

  group('Absensi: foto pulang tampil lagi', () {
    testWidgets('sudah pulang dengan selfie: foto Masuk dan Pulang', (tester) async {
      await _pumpAttendance(
          tester, _dayWith(checkOut: '2026-12-12T19:18:04+07:00', checkOutPhoto: 'http://localhost/uploads/pulang.jpg'));
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('foto-masuk')), findsOneWidget);
      expect(find.byKey(const ValueKey('foto-pulang')), findsOneWidget);
      expect(find.byKey(const ValueKey('foto-pulang-kosong')), findsNothing);
    });

    testWidgets('pulang ditutup sistem: keterangan tanpa foto', (tester) async {
      await _pumpAttendance(tester, _dayWith(checkOut: '2026-12-12T19:50:00+07:00', checkOutStatus: 'auto'));
      expect(find.byKey(const ValueKey('foto-masuk')), findsOneWidget);
      expect(find.byKey(const ValueKey('foto-pulang')), findsNothing);
      expect(find.text('Pulang tanpa foto'), findsOneWidget);
    });

    testWidgets('belum pulang: hanya foto Masuk', (tester) async {
      await _pumpAttendance(tester, _dayWith());
      expect(find.byKey(const ValueKey('foto-masuk')), findsOneWidget);
      expect(find.byKey(const ValueKey('foto-pulang')), findsNothing);
      expect(find.byKey(const ValueKey('foto-pulang-kosong')), findsNothing);
    });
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
