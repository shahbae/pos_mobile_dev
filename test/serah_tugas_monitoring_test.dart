import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/models/my_day_model.dart';
import 'package:pos_mobile/data/repositories/kitchen_repository.dart';
import 'package:pos_mobile/data/services/sse_client.dart';
import 'package:pos_mobile/presentation/pages/kitchen/kitchen_display_page.dart';
import 'package:pos_mobile/presentation/providers/attendance_provider.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';
import 'package:pos_mobile/presentation/providers/duty_provider.dart';
import 'package:pos_mobile/presentation/providers/kitchen_provider.dart';
import 'package:pos_mobile/theme/app_theme.dart';

// No. 106 (revisi 20 Des 2026): selama izin keluar, Monitoring yang menyerahkan
// tugas pindah ke penerimanya. Menu Kasir (POS) tidak ikut pindah.

class _Repo implements KitchenRepository {
  @override
  Future<List<KitchenOrder>> listActive({int? branchId, bool withSkipped = false, bool withScheduled = false}) async => const [];
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Kitchen extends KitchenDisplayNotifier {
  _Kitchen({super.onDutyChanged}) : super(_Repo(), 8) {
    state = KitchenDisplayState(
      orders: [
        KitchenOrder(
          id: 1,
          branchId: 8,
          status: kitchenStatusQueued,
          queueNo: 1,
          paidAt: DateTime.now(),
          items: const [KitchenOrderItem(id: 3, name: 'Es Teh', qty: 1)],
        ),
      ],
      loading: false,
      connected: true,
    );
  }
  KitchenDisplayState get now => state;

  @override
  Future<void> start() async {}
}

class _FixedAuth extends StateNotifier<AuthState> implements AuthNotifier {
  _FixedAuth(super.state);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

MyDay _day(String duty, {Map<String, dynamic>? handover}) => MyDay.fromJson({
  'date': '2026-12-20',
  'now': '2026-12-20T09:00:00+07:00',
  'shifts': [
    {
      'schedule_id': 83,
      'date': '2026-12-20',
      'shift_code': {'id': 1, 'name': 'Shift 1', 'short_name': 'S1', 'kind': 'work'},
      'duty': duty,
      'location': {'type': 'branch', 'id': 8, 'name': 'Juntikedokan'},
      'status': 'checked_in',
    },
  ],
  'attendances': const [],
  'handover': handover,
}, receivedAt: DateTime.now());

Map<String, dynamic> _taken(String name, String duty) => {
  'branch_id': 8,
  'handed_to': '',
  'taken_from': [
    {'user_id': 31, 'name': name, 'duty': duty},
  ],
};
const _gone = {'branch_id': 8, 'handed_to': 'Budiarto', 'taken_from': <Object>[]};

Future<void> _pump(WidgetTester tester, MyDay day, {List<String> roles = const ['karyawan']}) async {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        kitchenDisplayProvider.overrideWith((ref) => _Kitchen()),
        myDayProvider.overrideWith((ref) async => day),
        authProvider.overrideWith((ref) => _FixedAuth(AuthState(status: AuthStatus.authenticated, role: roles.first, roles: roles, branchId: 8))),
      ],
      child: MaterialApp(theme: AppTheme.lightTheme, home: const KitchenDisplayPage()),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await initializeDateFormatting('id_ID');
    const codec = StandardMessageCodec();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => codec.encodeMessage(<Object?>[null]),
    );
  });

  group('tugas Monitoring', () {
    test('server lama tanpa handover: seperti biasa', () {
      final day = _day('cashier');
      expect(day.monitoringDutiesAtBranch(8), ['cashier']);
    });

    test('penerima memegang tugasnya sendiri dan tugas rekan; POS tetap dari jadwalnya', () {
      final day = _day('server', handover: _taken('Aenah', 'cashier'));
      expect(day.monitoringDutiesAtBranch(8), ['server', 'cashier']);
      expect(kitchenViewsForDuties(day.monitoringDutiesAtBranch(8)), {KitchenView.server, KitchenView.cashier});
      expect(cashierDutyOf(day, 8), isFalse, reason: 'menu Kasir tidak ikut pindah');
    });

    test('yang menyerahkan tidak memegang apa pun, tetapi POS-nya tetap', () {
      final day = _day('cashier', handover: _gone);
      expect(day.monitoringDutiesAtBranch(8), isEmpty);
      expect(cashierDutyOf(day, 8), isTrue);
    });

    test('serah tugas di cabang lain tidak berpengaruh', () {
      final day = _day('server', handover: {..._taken('Aenah', 'cashier'), 'branch_id': 7});
      expect(day.monitoringDutiesAtBranch(8), ['server']);
    });
  });

  testWidgets('penerima: dua tampilan dan keterangan dari siapa', (tester) async {
    await _pump(tester, _day('server', handover: _taken('Aenah', 'cashier')));
    expect(tester.takeException(), isNull);
    expect(find.text('Kamu juga memegang tugas Kasir dari Aenah yang sedang izin keluar.'), findsOneWidget);
    expect(find.textContaining('Penyaji ('), findsOneWidget);
    expect(find.textContaining('Kasir ('), findsOneWidget);
  });

  testWidgets('yang izin keluar: antrean diganti keterangan pemegangnya', (tester) async {
    await _pump(tester, _day('cashier', handover: _gone));
    expect(tester.takeException(), isNull);
    expect(find.text('Tugasmu sedang dipegang Budiarto'), findsOneWidget);
    expect(find.text('Es Teh'), findsNothing);
  });

  testWidgets('leader yang menyerahkan tugas tetap melihat keduanya', (tester) async {
    await _pump(tester, _day('cashier', handover: _gone), roles: ['leader']);
    expect(tester.takeException(), isNull);
    expect(find.textContaining('Tugasmu sedang dipegang'), findsNothing);
    expect(find.textContaining('Penyaji ('), findsOneWidget);
  });

  test('kabar duty.changed membaca ulang tugas tanpa mengubah antrean', () {
    var calls = 0;
    final k = _Kitchen(onDutyChanged: () => calls++);
    k.handleEventForTest(const SseEvent('duty.changed', '{"branch_id":8}'));
    expect(calls, 1);
    expect(k.now.orders, hasLength(1));
    k.dispose();
  });
}
