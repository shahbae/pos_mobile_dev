import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/models/my_day_model.dart';
import 'package:pos_mobile/data/repositories/kitchen_repository.dart';
import 'package:pos_mobile/presentation/providers/kitchen_provider.dart';
import 'package:pos_mobile/presentation/providers/pickup_print_provider.dart';
import 'package:pos_mobile/presentation/widgets/pickup_print_watcher.dart';
import 'package:pos_mobile/theme/app_theme.dart';

/// PU13: nota pesanan web tercetak di HP kasir, sekali, bukan di HP penyaji.

KitchenOrder _web(int id, {String status = kitchenStatusReady, bool printed = false}) => KitchenOrder(
      id: id,
      branchId: 12,
      status: status,
      source: kitchenSourceWebPickup,
      pickup: KitchenPickup(id: 100 + id, orderNo: 'P00$id', printed: printed),
    );

class _Repo implements KitchenRepository {
  final claims = <int>[];
  bool grant = true;

  @override
  Future<bool> claimPickupPrint(int pickupId, String device) async {
    claims.add(pickupId);
    return grant;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Kitchen extends KitchenDisplayNotifier {
  _Kitchen(super.repo, super.branchId);
  int starts = 0;

  @override
  Future<void> start() async => starts++;

  void show(List<KitchenOrder> orders) => state = state.copyWith(orders: orders, loading: false);
}

MyDay _day(String? duty) => MyDay.fromJson({
      'date': '2026-12-22',
      'shifts': [
        if (duty != null)
          {
            'schedule_id': 1,
            'date': '2026-12-22',
            'duty': duty,
            'location': {'type': 'branch', 'id': 12, 'name': 'JUNTIKEBON'},
            'shift_code': {'id': 1, 'name': 'Shift 1', 'kind': 'work', 'start_time': '07:00', 'end_time': '15:00'},
          },
      ],
    });

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('HP mana yang mencetak', () {
    bool prints(List<String> held, String? duty, {int? branch = 12}) => printsWebPickup(held: held, day: _day(duty), branchId: branch);

    test('kasir ya, penyaji tidak, dua tugas ya', () {
      expect(prints(['karyawan'], 'cashier'), isTrue);
      expect(prints(['karyawan'], 'server'), isFalse);
      expect(prints(['karyawan'], 'both'), isTrue);
    });
    test('leader/owner hanya bila terjadwal kasir', () {
      expect(prints(['leader'], null), isFalse);
      expect(prints(['owner'], null), isFalse);
      expect(prints(['karyawan', 'leader'], 'cashier'), isTrue);
    });
    test('karyawan tanpa jadwal ikut; tugas belum terbaca atau tanpa cabang tidak', () {
      expect(prints(['karyawan'], null), isTrue);
      expect(prints(['karyawan'], 'cashier', branch: null), isFalse);
      expect(printsWebPickup(held: ['karyawan'], day: null, branchId: 12), isFalse);
    });
  });

  group('PickupAutoPrinter', () {
    late List<int> claimed, printed;
    late List<String?> results;
    late bool grant, printer;
    String? fail;
    late PickupAutoPrinter p;
    setUp(() {
      claimed = [];
      printed = [];
      results = [];
      grant = printer = true;
      fail = null;
      p = PickupAutoPrinter(
        hasPrinter: () async => printer,
        claim: (id) async {
          claimed.add(id);
          return grant;
        },
        print: (o) async {
          printed.add(o.id);
          return fail;
        },
        onResult: (_, e) => results.add(e),
      );
    });

    test('hanya yang Siap dan belum tercetak, sekali saja', () async {
      final orders = [_web(1), _web(2, printed: true), _web(3, status: kitchenStatusPreparing), const KitchenOrder(id: 4, branchId: 12, status: kitchenStatusReady)];
      expect(await p.run(orders), isFalse);
      expect(await p.run(orders), isFalse);
      expect(printed, [1]);
      expect(claimed, [101]);
    });
    test('jatah dipegang HP lain: tidak mencetak, dicek lagi', () async {
      grant = false;
      expect(await p.run([_web(1)]), isTrue);
      expect(printed, isEmpty);
      grant = true;
      expect(await p.run([_web(1)]), isFalse);
      expect(printed, [1]);
    });
    test('gagal cetak: diberi tahu, tidak diulang sendiri', () async {
      fail = 'printer mati';
      await p.run([_web(1)]);
      await p.run([_web(1)]);
      expect(printed, [1]);
      expect(results, ['printer mati']);
    });
    test('tanpa printer: jatah tidak diambil', () async {
      printer = false;
      expect(await p.run([_web(1)]), isTrue);
      expect(claimed, isEmpty);
    });
    test('panggilan bersamaan tidak mencetak dua kali', () async {
      await Future.wait([p.run([_web(1)]), p.run([_web(1)])]);
      expect(printed, [1]);
    });
  });

  group('pengawas', () {
    Future<(_Kitchen, _Repo, List<int>)> pump(WidgetTester tester, {required bool cashier}) async {
      FlutterSecureStorage.setMockInitialValues({'PRINTER_MAC': 'AA:BB'});
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final repo = _Repo();
      final kitchen = _Kitchen(repo, 12);
      final printed = <int>[];
      await tester.pumpWidget(ProviderScope(
        overrides: [
          printsWebPickupProvider.overrideWithValue(cashier),
          kitchenRepositoryProvider.overrideWithValue(repo),
          kitchenDisplayProvider.overrideWith((ref) => kitchen),
          webPickupPrinterProvider.overrideWithValue((o) async {
            printed.add(o.id);
            return null;
          }),
        ],
        child: MaterialApp(theme: AppTheme.lightTheme, home: const PickupPrintWatcher(child: Scaffold(body: Text('Beranda')))),
      ));
      await tester.pump();
      return (kitchen, repo, printed);
    }

    testWidgets('HP kasir: tersambung, dan Siap mencetak walau di Beranda', (tester) async {
      final (kitchen, repo, printed) = await pump(tester, cashier: true);
      expect(kitchen.starts, 1);
      kitchen.show([_web(1, status: kitchenStatusPreparing)]);
      await tester.pump(const Duration(seconds: 2));
      expect(printed, isEmpty);
      kitchen.show([_web(1)]);
      await tester.pump(const Duration(seconds: 2));
      await tester.pump();
      expect(repo.claims, [101]);
      expect(printed, [1]);
      expect(find.text('Nota WEB PICKUP P001 tercetak.'), findsOneWidget);
    });

    testWidgets('jatah belum didapat: dicoba lagi sendiri', (tester) async {
      final (kitchen, repo, printed) = await pump(tester, cashier: true);
      repo.grant = false;
      kitchen.show([_web(1)]);
      await tester.pump(const Duration(seconds: 2));
      expect(printed, isEmpty);
      repo.grant = true;
      await tester.pump(const Duration(seconds: 16));
      await tester.pump();
      expect(printed, [1]);
    });

    testWidgets('HP penyaji: tidak tersambung dan tidak mencetak', (tester) async {
      final (kitchen, repo, printed) = await pump(tester, cashier: false);
      kitchen.show([_web(1)]);
      await tester.pump(const Duration(seconds: 20));
      expect(kitchen.starts, 0);
      expect(repo.claims, isEmpty);
      expect(printed, isEmpty);
    });
  });
}
