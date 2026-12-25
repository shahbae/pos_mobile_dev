import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:pos_mobile/core/auth/role_access.dart';
import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/models/my_day_model.dart';
import 'package:pos_mobile/data/models/plastic_model.dart';
import 'package:pos_mobile/data/models/sedotan_model.dart';
import 'package:pos_mobile/data/repositories/kitchen_repository.dart';
import 'package:pos_mobile/data/services/sse_client.dart';
import 'package:pos_mobile/presentation/pages/kitchen/kitchen_display_page.dart';
import 'package:pos_mobile/presentation/providers/attendance_provider.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';
import 'package:pos_mobile/presentation/providers/duty_provider.dart';
import 'package:pos_mobile/presentation/providers/kitchen_provider.dart';
import 'package:pos_mobile/presentation/providers/plastic_provider.dart';
import 'package:pos_mobile/presentation/providers/sedotan_provider.dart';
import 'package:pos_mobile/presentation/widgets/kitchen_queue_strip.dart';
import 'package:pos_mobile/presentation/widgets/pickup_actions.dart';
import 'package:pos_mobile/presentation/widgets/push_binder.dart';
import 'package:pos_mobile/theme/app_theme.dart';

/// Web Pickup di app kasir (Tahap 8 langkah 6): kartu WEB PICKUP, Terjadwal,
/// Selesai dengan kantong & sedotan, Tidak diambil, Tidak bisa dibuat, alarm, dan
/// pengingat Tutup Shift. Kontrak: be-pos docs/api-web-pickup-fe.md §5–6.

class _Repo implements KitchenRepository {
  final calls = <String>[];
  List<KitchenOrder> snapshot = const [];
  bool lastWithScheduled = false;
  Object? failWith;
  Map<int, int>? lastPlastics;
  Map<int, int>? lastSedotans;

  @override
  Future<List<KitchenOrder>> listActive({int? branchId, bool withSkipped = false, bool withScheduled = false}) async {
    lastWithScheduled = withScheduled;
    return snapshot;
  }

  @override
  Future<KitchenOrder> updateStatus(int orderId, String status) async {
    calls.add('status $orderId:$status');
    return KitchenOrder(id: orderId, branchId: 12, status: status);
  }

  @override
  Future<void> completePickup(int pickupId, {Map<int, int> plastics = const {}, Map<int, int> sedotans = const {}}) async {
    calls.add('complete $pickupId');
    lastPlastics = Map.of(plastics);
    lastSedotans = Map.of(sedotans);
    if (failWith != null) throw failWith!;
  }

  @override
  Future<PickupPackaging> savePickupPackaging(int pickupId, {Map<int, int> plastics = const {}, Map<int, int> sedotans = const {}}) async {
    calls.add('packaging $pickupId');
    lastPlastics = Map.of(plastics);
    lastSedotans = Map.of(sedotans);
    if (failWith != null) throw failWith!;
    return PickupPackaging(
      plastics: [
        for (final p in _plastics)
          if ((plastics[p.id] ?? 0) > 0) PickupPackagingItem(id: p.id, name: p.name, qty: plastics[p.id]!),
      ],
      sedotans: [
        for (final x in _sedotans)
          if ((sedotans[x.id] ?? 0) > 0) PickupPackagingItem(id: x.id, name: x.name, qty: sedotans[x.id]!),
      ],
    );
  }

  @override
  Future<void> markPickupNoShow(int pickupId) async {
    calls.add('noshow $pickupId');
    if (failWith != null) throw failWith!;
  }

  @override
  Future<void> markPickupFailed(int pickupId, String reason) async {
    calls.add('fail $pickupId:$reason');
    if (failWith != null) throw failWith!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Kitchen extends KitchenDisplayNotifier {
  _Kitchen(_Repo repo, {List<KitchenOrder> orders = const [], List<KitchenOrder> scheduled = const [], void Function(String)? silence})
    : super(repo, 12, silenceAlarm: silence) {
    state = KitchenDisplayState(orders: orders, scheduled: scheduled, loading: false, connected: true);
  }

  @override
  Future<void> start() async {}
}

class _FixedAuth extends StateNotifier<AuthState> implements AuthNotifier {
  _FixedAuth(super.state);

  @override
  Future<bool> refreshSession() async => false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

const _items = [
  KitchenOrderItem(id: 1, name: 'Original tea', variantName: 'XL Normal', qty: 3),
  KitchenOrderItem(id: 2, name: 'Coffe lattee', variantName: 'M Normal', qty: 1, toppings: ['Oreo']),
];

KitchenOrder _web(int id, int pickupId, String no, String status, {Duration pickupIn = const Duration(minutes: 20)}) => KitchenOrder(
  id: id,
  branchId: 12,
  status: status,
  source: kitchenSourceWebPickup,
  paymentMethod: 'qris',
  paidAt: DateTime.now().subtract(const Duration(minutes: 3)),
  pickup: KitchenPickup(id: pickupId, orderNo: no, pickupAt: DateTime.now().add(pickupIn), customerName: 'Rina'),
  items: _items,
);

KitchenOrder _kasir(int id, int queue, String status) => KitchenOrder(
  id: id,
  branchId: 12,
  status: status,
  queueNo: queue,
  paymentMethod: 'cash',
  paidAt: DateTime.now().subtract(const Duration(minutes: 2)),
  items: const [KitchenOrderItem(id: 3, name: 'Es Teh', qty: 1)],
);

final _plastics = [
  Plastic(id: 1, name: 'Kantong 1 cup', packagingType: 'bungkus'),
  Plastic(id: 7, name: 'Cup 16 oz', packagingType: 'wadah'),
  Plastic(id: 2, name: 'Kantong 2 cup', packagingType: 'bungkus'),
];

final _sedotans = [
  Sedotan(id: 3, name: 'Sedotan besar', autoFor: SedotanAutoFor.withTopping),
  Sedotan(id: 4, name: 'Sedotan kecil', autoFor: SedotanAutoFor.withoutTopping),
  Sedotan(id: 5, name: 'Tutup cup'),
];

MyDay _dutyDay(String duty) => MyDay.fromJson({
  'date': '2026-12-23',
  'shifts': [
    {
      'schedule_id': 1,
      'date': '2026-12-23',
      'shift_code': {'id': 2, 'name': 'Shift 2', 'short_name': 'S2', 'kind': 'work'},
      'duty': duty,
      'location': {'type': 'branch', 'id': 12, 'name': 'Juntikebon'},
      'status': 'checked_in',
    },
  ],
  'attendances': const [],
}, receivedAt: DateTime.now());

List<Override> _overrides(_Kitchen kitchen, {List<String> roles = const ['karyawan'], String duty = 'server', _Repo? repo}) => [
  myDayProvider.overrideWith((ref) async => _dutyDay(duty)),
  kitchenDisplayProvider.overrideWith((ref) => kitchen),
  kitchenViewsProvider.overrideWithValue({KitchenView.cashier}),
  authProvider.overrideWith((ref) => _FixedAuth(AuthState(status: AuthStatus.authenticated, role: roles.first, roles: roles, branchId: 12))),
  plasticListProvider.overrideWith((ref) async => _plastics),
  sedotanListProvider.overrideWith((ref) async => _sedotans),
  if (repo != null) kitchenRepositoryProvider.overrideWithValue(repo),
];

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<void> _pumpPage(WidgetTester tester, _Kitchen kitchen, {List<String> roles = const ['karyawan'], String duty = 'server'}) async {
  _phone(tester);
  await tester.pumpWidget(
    ProviderScope(
      overrides: _overrides(kitchen, roles: roles, duty: duty),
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

  group('model', () {
    test('kartu web dari JSON: nomor P, nama dari pesanan web, jam ambil', () {
      final o = KitchenOrder.fromJson({
        'id': 952,
        'branch_id': 12,
        'status': 'scheduled',
        'queue_no': 0,
        'source': 'web_pickup',
        'customer_name': '',
        'pickup': {'id': 7, 'order_no': 'P012', 'pickup_at': '2026-12-07T19:00:00+07:00', 'customer_name': 'Rina'},
        'items': [
          {'id': 1, 'name': 'Original tea', 'variant_name': 'XL Normal', 'qty': 3, 'toppings': []},
        ],
      });
      expect(o.isWebPickup, isTrue);
      expect(o.displayNumber, 'P012');
      expect(o.shortNumber, 'P012');
      expect(o.displayCustomer, 'Rina');
      expect(o.pickup!.id, 7);
      expect(o.pickup!.pushTag, 'pickup-7');
      expect(o.pickup!.pickupAt, DateTime.parse('2026-12-07T19:00:00+07:00').toLocal());
      expect(kitchenStatusLabel(o.status), 'Terjadwal');
    });

    test('plastik & sedotan tersimpan dari JSON; tanpa isian = belum dipilih', () {
      KitchenOrder parse(Object? packaging) => KitchenOrder.fromJson({
        'id': 1,
        'branch_id': 12,
        'status': 'ready',
        'source': 'web_pickup',
        'pickup': {'id': 7, 'order_no': 'P012', if (packaging != null) 'packaging': packaging},
      });
      expect(parse(null).pickup!.packaging, isNull);
      expect(parse({'plastics': [], 'sedotans': []}).pickup!.packaging!.label, 'Tanpa plastik & sedotan');
      final saved = parse({
        'plastics': [
          {'id': 1, 'name': 'Plastik 1cup', 'qty': 1},
        ],
        'sedotans': [
          {'id': 4, 'name': 'Sedotan kecil', 'qty': 2},
        ],
      });
      expect(saved.pickup!.packaging!.label, 'Plastik 1cup ×1 · Sedotan kecil ×2');
      expect(saved.pickup!.packaging!.plasticQty, {1: 1});
      expect(saved.copyWith(status: kitchenStatusReady).pickup!.packaging, isNotNull, reason: 'copyWith tidak menghilangkannya');
    });

    test('kartu kasir lama tidak berubah', () {
      final o = KitchenOrder.fromJson({'id': 1, 'branch_id': 12, 'status': 'queued', 'queue_no': 5, 'customer_name': 'Budi'});
      expect(o.isWebPickup, isFalse);
      expect(o.displayNumber, 'Antrian 5');
      expect(o.displayCustomer, 'Budi');
      expect(o.noShowDue(DateTime.now()), isFalse);
    });

    test('Tidak diambil baru boleh sesudah jam ambil', () {
      final o = _web(1, 7, 'P001', kitchenStatusReady);
      expect(o.noShowDue(DateTime.now()), isFalse);
      expect(o.noShowDue(DateTime.now().add(const Duration(minutes: 21))), isTrue);
    });

    test('sedotan otomatis: besar untuk gelas bertopping, kecil untuk sisanya', () {
      final o = _web(1, 7, 'P001', kitchenStatusReady);
      expect(pickupSedotanAutoQty(o, SedotanAutoFor.withTopping), 1);
      expect(pickupSedotanAutoQty(o, SedotanAutoFor.withoutTopping), 3);
      expect(pickupSedotanAutoQty(o, SedotanAutoFor.none), 0);
    });

    test('Tidak bisa dibuat: owner, SPV, leader, dan karyawan yang bertugas kasir', () {
      for (final r in ['leader', 'supervisor', 'owner']) {
        expect(canMarkPickupFailed([r], onCashierDuty: false), isTrue, reason: r);
      }
      expect(canMarkPickupFailed(['karyawan'], onCashierDuty: false), isFalse);
      expect(canMarkPickupFailed(['karyawan'], onCashierDuty: true), isTrue);
      expect(canMarkPickupFailed(['finance'], onCashierDuty: true), isFalse);
    });
  });

  group('notifier', () {
    test('snapshot meminta Terjadwal dan memisahkannya, urut jam ambil', () async {
      final repo = _Repo()
        ..snapshot = [
          _web(1, 11, 'P003', kitchenStatusScheduled, pickupIn: const Duration(hours: 3)),
          _kasir(2, 4, kitchenStatusQueued),
          _web(3, 13, 'P002', kitchenStatusScheduled, pickupIn: const Duration(hours: 1)),
          _web(4, 14, 'P001', kitchenStatusQueued),
        ];
      final k = _Kitchen(repo);
      await k.refresh();
      expect(repo.lastWithScheduled, isTrue);
      // Antrean urut waktu bayar (web dibayar 3 menit lalu, kasir 2 menit lalu).
      expect(k.state.orders.map((o) => o.id), [4, 2]);
      expect(k.state.scheduled.map((o) => o.displayNumber), ['P002', 'P003']);
    });

    test('SSE: naik antrean pindah dari Terjadwal; gagal & tidak diambil menghapus kartu', () {
      final k = _Kitchen(_Repo(), scheduled: [_web(1, 11, 'P001', kitchenStatusScheduled)], orders: [_web(2, 12, 'P002', kitchenStatusReady)]);
      String frame(int id, int pickupId, String no, String status) => jsonEncode({
        'id': id,
        'branch_id': 12,
        'status': status,
        'source': 'web_pickup',
        'pickup': {'id': pickupId, 'order_no': no, 'pickup_at': DateTime.now().toIso8601String(), 'customer_name': 'Rina'},
      });
      k.handleEventForTest(SseEvent('order.paid', frame(1, 11, 'P001', kitchenStatusQueued)));
      expect(k.state.scheduled, isEmpty);
      expect(k.state.orders.map((o) => o.displayNumber), containsAll(['P001', 'P002']));
      k.handleEventForTest(SseEvent('order.status_changed', frame(2, 12, 'P002', kitchenStatusClosed)));
      expect(k.state.orders.map((o) => o.displayNumber), ['P001']);
      k.handleEventForTest(SseEvent('order.voided', frame(1, 11, 'P001', kitchenStatusClosed)));
      expect(k.state.orders, isEmpty);
    });

    test('Selesai: kartu keluar, kantong & sedotan terkirim, alarm dihentikan', () async {
      final repo = _Repo();
      final silenced = <String>[];
      final k = _Kitchen(repo, orders: [_web(1, 7, 'P001', kitchenStatusReady)], silence: silenced.add);
      final err = await k.completePickup(k.state.orders.single, plastics: {1: 1}, sedotans: {3: 1, 4: 3});
      expect(err, isNull);
      expect(k.state.orders, isEmpty);
      expect(repo.calls, ['complete 7']);
      expect(repo.lastPlastics, {1: 1});
      expect(repo.lastSedotans, {3: 1, 4: 3});
      expect(silenced, ['pickup-7']);
    });

    test('Selesai ditolak server: kartu kembali, pesannya dikembalikan', () async {
      final repo = _Repo()..failWith = 'Stok Kantong 1 cup tidak cukup (sisa 0)';
      final k = _Kitchen(repo, orders: [_web(1, 7, 'P001', kitchenStatusReady)]);
      final err = await k.completePickup(k.state.orders.single, plastics: {1: 1});
      expect(err, 'Stok Kantong 1 cup tidak cukup (sisa 0)');
      expect(k.state.orders.single.displayNumber, 'P001');
    });

    test('Mulai Buat pesanan web menghentikan alarm "Buat sekarang"', () async {
      final silenced = <String>[];
      final k = _Kitchen(_Repo(), orders: [_web(1, 7, 'P001', kitchenStatusQueued), _kasir(2, 4, kitchenStatusQueued)], silence: silenced.add);
      await k.advance(k.state.orders.firstWhere((o) => o.isWebPickup));
      await k.advance(k.state.orders.firstWhere((o) => !o.isWebPickup));
      expect(silenced, ['pickup-7']);
    });
  });

  group('layar monitoring (360 dp)', () {
    testWidgets('kartu web, Terjadwal, Selesai, dan alarm berhenti saat dibuka', (tester) async {
      final silenced = <String>[];
      final k = _Kitchen(
        _Repo(),
        orders: [_web(1, 7, 'P001', kitchenStatusReady), _kasir(2, 4, kitchenStatusReady)],
        scheduled: [_web(3, 9, 'P002', kitchenStatusScheduled, pickupIn: const Duration(hours: 2))],
        silence: silenced.add,
      );
      await _pumpPage(tester, k);
      expect(tester.takeException(), isNull);
      expect(find.text('WEB PICKUP'), findsOneWidget);
      expect(find.text('P001'), findsOneWidget);
      expect(find.textContaining('Diambil pukul'), findsOneWidget);
      expect(find.text('Terjadwal (1)'), findsOneWidget);
      expect(find.textContaining('Berikutnya P002'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Selesai'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Diserahkan'), findsOneWidget, reason: 'pesanan kasir tetap Diserahkan');
      // Pesanan web: Tidak diambil (mati sebelum jam ambil), bukan Ditinggal.
      final noShow = tester.widget<TextButton>(find.widgetWithText(TextButton, 'Tidak diambil'));
      expect(noShow.onPressed, isNull);
      expect(find.widgetWithText(TextButton, 'Ditinggal'), findsOneWidget, reason: 'hanya untuk pesanan kasir');
      expect(find.text('QRIS'), findsNothing);
      expect(silenced, containsAll(['pickup-7', 'pickup-9']));
      // Penyaji tidak mendapat menu Tidak bisa dibuat.
      expect(find.byIcon(Icons.more_vert), findsNothing);
    });

    testWidgets('Selesai: hanya kantong, sedotan terisi otomatis, lalu terkirim', (tester) async {
      final repo = _Repo();
      final k = _Kitchen(repo, orders: [_web(1, 7, 'P001', kitchenStatusReady)]);
      await _pumpPage(tester, k);
      await tester.tap(find.widgetWithText(FilledButton, 'Selesai'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Kantong 1 cup'), findsOneWidget);
      expect(find.text('Kantong 2 cup'), findsOneWidget);
      expect(find.text('Cup 16 oz'), findsNothing, reason: 'wadah sudah terpotong otomatis');
      await tester.tap(find.byTooltip('Tambah Kantong 1 cup'));
      await tester.pump();
      final submit = find.widgetWithText(FilledButton, 'Serahkan ke pelanggan');
      expect(submit, findsOneWidget);
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(repo.calls, ['complete 7']);
      expect(repo.lastPlastics, {1: 1});
      expect(repo.lastSedotans, {3: 1, 4: 3, 5: 0});
      expect(find.text('P001 diserahkan'), findsOneWidget);
      expect(k.state.orders, isEmpty);
    });

    testWidgets('Simpan dulu: pesanan tetap di layar, lalu terisi lagi saat Selesai', (tester) async {
      final repo = _Repo();
      final k = _Kitchen(repo, orders: [_web(1, 7, 'P001', kitchenStatusReady)]);
      await _pumpPage(tester, k);
      expect(find.text('Pilih plastik & sedotan'), findsOneWidget);
      await tester.tap(find.text('Pilih plastik & sedotan'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Tambah Kantong 1 cup'));
      await tester.tap(find.byTooltip('Kurangi Sedotan kecil'));
      await tester.pump();
      await tester.tap(find.text('Simpan dulu, pelanggan belum datang'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(repo.calls, ['packaging 7'], reason: 'tidak ikut menyelesaikan');
      expect(k.state.orders.single.status, kitchenStatusReady);
      expect(find.textContaining('tersimpan. Tekan Selesai saat pelanggan datang'), findsOneWidget);
      expect(find.text('Kantong 1 cup ×1 · Sedotan besar ×1 · Sedotan kecil ×2'), findsOneWidget);
      expect(find.text('Pilih plastik & sedotan'), findsNothing);

      // Pelanggan datang: pilihannya sudah terisi, bukan kembali ke bawaan.
      await tester.tap(find.widgetWithText(FilledButton, 'Selesai'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Serahkan ke pelanggan'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['packaging 7', 'complete 7']);
      expect(repo.lastPlastics, {1: 1});
      expect(repo.lastSedotans, {3: 1, 4: 2});
      expect(k.state.orders, isEmpty);
    });

    testWidgets('Simpan dulu ditolak (kantong habis): lembar tetap terbuka, kartu belum bertanda', (tester) async {
      final repo = _Repo()..failWith = 'Stok Kantong 1 cup tidak cukup (sisa 0)';
      final k = _Kitchen(repo, orders: [_web(1, 7, 'P001', kitchenStatusReady)]);
      await _pumpPage(tester, k);
      await tester.tap(find.text('Pilih plastik & sedotan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Simpan dulu, pelanggan belum datang'));
      await tester.pumpAndSettle();
      expect(find.text('Stok Kantong 1 cup tidak cukup (sisa 0)'), findsOneWidget);
      expect(find.text('Simpan dulu, pelanggan belum datang'), findsOneWidget);
      expect(k.state.orders.single.pickup!.packaging, isNull);
    });

    testWidgets('baris plastik & sedotan hanya di pesanan web yang Siap', (tester) async {
      final k = _Kitchen(_Repo(), orders: [_web(1, 7, 'P001', kitchenStatusPreparing), _kasir(2, 4, kitchenStatusReady)]);
      await _pumpPage(tester, k);
      expect(find.text('Pilih plastik & sedotan'), findsNothing);
    });

    testWidgets('Selesai ditolak (kantong habis): pesan tampil, lembar tetap terbuka', (tester) async {
      final repo = _Repo()..failWith = 'Stok Kantong 1 cup tidak cukup (sisa 0)';
      final k = _Kitchen(repo, orders: [_web(1, 7, 'P001', kitchenStatusReady)]);
      await _pumpPage(tester, k);
      await tester.tap(find.widgetWithText(FilledButton, 'Selesai'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Serahkan ke pelanggan'));
      await tester.pumpAndSettle();
      expect(find.text('Stok Kantong 1 cup tidak cukup (sisa 0)'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Serahkan ke pelanggan'), findsOneWidget);
      expect(k.state.orders.single.displayNumber, 'P001');
    });

    testWidgets('Tidak diambil sesudah jam ambil: konfirmasi lalu terkirim', (tester) async {
      final repo = _Repo();
      final k = _Kitchen(repo, orders: [_web(1, 7, 'P001', kitchenStatusReady, pickupIn: const Duration(minutes: -5))]);
      await _pumpPage(tester, k);
      await tester.tap(find.widgetWithText(TextButton, 'Tidak diambil'));
      await tester.pumpAndSettle();
      expect(find.text('P001 tidak diambil?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Tidak diambil'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['noshow 7']);
      expect(find.text('P001 ditandai tidak diambil'), findsOneWidget);
    });

    testWidgets('kartu terpenuh (leader, web Siap, lewat jam ambil) tidak meluber; kartu kasir Siap juga', (tester) async {
      final k = _Kitchen(
        _Repo(),
        orders: [
          _web(1, 7, 'P001', kitchenStatusReady, pickupIn: const Duration(minutes: -5)),
          _kasir(2, 4, kitchenStatusReady),
        ],
      );
      await _pumpPage(tester, k, roles: ['leader']);
      expect(tester.takeException(), isNull);
      expect(find.byIcon(Icons.more_vert), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Selesai'), findsOneWidget);
      expect(tester.widget<TextButton>(find.widgetWithText(TextButton, 'Tidak diambil')).onPressed, isNotNull);
    });

    testWidgets('kasir bertugas: Tidak bisa dibuat dari kartu', (tester) async {
      final repo = _Repo();
      final k = _Kitchen(repo, orders: [_web(1, 7, 'P001', kitchenStatusQueued)]);
      await _pumpPage(tester, k, duty: 'cashier');
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tidak bisa dibuat'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.enterText(find.byType(TextField), 'bahan habis');
      await tester.pump();
      await tester.tap(find.widgetWithText(FilledButton, 'Tandai'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['fail 7:bahan habis']);
    });

    testWidgets('leader: Tidak bisa dibuat dari kartu dengan alasan', (tester) async {
      final repo = _Repo();
      final k = _Kitchen(repo, orders: [_web(1, 7, 'P001', kitchenStatusPreparing)]);
      await _pumpPage(tester, k, roles: ['leader']);
      await tester.tap(find.byIcon(Icons.more_vert));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Tidak bisa dibuat'));
      await tester.pumpAndSettle();
      final submit = find.widgetWithText(FilledButton, 'Tandai');
      expect(tester.widget<FilledButton>(submit).onPressed, isNull, reason: 'alasan minimal 3 huruf');
      await tester.enterText(find.byType(TextField), 'listrik mati');
      await tester.pump();
      await tester.tap(submit);
      await tester.pumpAndSettle();
      expect(repo.calls, ['fail 7:listrik mati']);
      expect(k.state.orders, isEmpty);
    });
  });

  group('pita antrean & lain-lain', () {
    testWidgets('pita: nomor P, ketuk → Selesai & Tidak diambil', (tester) async {
      final k = _Kitchen(_Repo(), orders: [_web(1, 7, 'P001', kitchenStatusReady)]);
      _phone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(k),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Scaffold(appBar: AppBar(title: const KitchenQueueStrip(), titleSpacing: 0)),
          ),
        ),
      );
      await tester.pump();
      expect(find.textContaining('P001'), findsOneWidget);
      await tester.tap(find.textContaining('P001'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('WEB PICKUP'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Selesai'), findsOneWidget);
      expect(tester.widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Tidak diambil')).onPressed, isNull);
      expect(find.textContaining('sesudah jam ambil'), findsOneWidget);
      expect(find.textContaining('Tidak bisa dibuat'), findsNothing, reason: 'penyaji');
      await tester.tap(find.text('Pilih plastik & sedotan'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Simpan dulu, pelanggan belum datang'), findsOneWidget);
    });

    testWidgets('Tutup Shift: diingatkan pesanan web yang belum diambil', (tester) async {
      final repo = _Repo()
        ..snapshot = [
          _web(1, 7, 'P001', kitchenStatusReady),
          _web(2, 8, 'P002', kitchenStatusScheduled, pickupIn: const Duration(hours: 2)),
          _kasir(3, 4, kitchenStatusQueued),
        ];
      final k = _Kitchen(repo);
      _phone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(k, repo: repo),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Center(
                  child: TextButton(onPressed: () => remindOpenWebOrders(context, ref), child: const Text('tutup')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('tutup'));
      await tester.pumpAndSettle();
      expect(find.text('Masih ada 2 pesanan web belum diambil:'), findsOneWidget);
      expect(find.textContaining('P002'), findsOneWidget);
      expect(find.textContaining('tetap tampil di Monitoring'), findsOneWidget);
      await tester.tap(find.text('Lanjut tutup shift'));
      await tester.pumpAndSettle();
      expect(find.text('Masih ada 2 pesanan web belum diambil:'), findsNothing);
    });

    testWidgets('Tutup Shift tanpa pesanan web: tidak ada dialog', (tester) async {
      final repo = _Repo()..snapshot = [_kasir(3, 4, kitchenStatusQueued)];
      final k = _Kitchen(repo);
      _phone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(k, repo: repo),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Consumer(
              builder: (context, ref, _) => Scaffold(
                body: Center(
                  child: TextButton(onPressed: () => remindOpenWebOrders(context, ref), child: const Text('tutup')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('tutup'));
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('ketukan notifikasi app:/kitchen membuka Monitoring', (tester) async {
      final k = _Kitchen(_Repo(), orders: [_web(1, 7, 'P001', kitchenStatusQueued)]);
      _phone(tester);
      await tester.pumpWidget(
        ProviderScope(
          overrides: _overrides(k),
          child: MaterialApp(
            theme: AppTheme.lightTheme,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: TextButton(onPressed: () => openPushTarget(context, 'app:/kitchen'), child: const Text('buka')),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('buka'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(KitchenDisplayPage), findsOneWidget);
      expect(find.text('P001'), findsOneWidget);
    });
  });
}
