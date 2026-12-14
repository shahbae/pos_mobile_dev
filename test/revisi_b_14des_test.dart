import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/models/shipment_model.dart';
import 'package:pos_mobile/data/models/stock_request_model.dart';
import 'package:pos_mobile/data/repositories/kitchen_repository.dart';
import 'package:pos_mobile/data/repositories/shipment_repository.dart';
import 'package:pos_mobile/data/repositories/stock_request_repository.dart';
import 'package:pos_mobile/presentation/pages/shipments/shipment_receive_page.dart';
import 'package:pos_mobile/presentation/pages/stock_requests/stock_request_form_page.dart';
import 'package:pos_mobile/presentation/providers/kitchen_provider.dart';
import 'package:pos_mobile/presentation/providers/shipment_provider.dart';
import 'package:pos_mobile/presentation/providers/stock_request_provider.dart';
import 'package:pos_mobile/presentation/widgets/kitchen_queue_strip.dart';
import 'package:pos_mobile/theme/app_theme.dart';

// Prioritas B (revisi 12 & 13 Des) sisi app kasir:
// K2 Antar/Pick up paling atas & wajib, K3 pick up 30 menit, K7 foto dari
// galeri, K9 nama penerima jatah, K10 tanda kantong plastik jatah.
// K4 diuji di kpi_tahap7_kasir_test (form pengeluaran tanpa kategori).

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

class _FakePicker extends ImagePickerPlatform {
  final sources = <ImageSource>[];

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    sources.add(source);
    return XFile.fromData(_png, name: 'foto.jpg', mimeType: 'image/jpeg');
  }
}

class _FakeShipments implements ShipmentRepository {
  final List<String> calls = [];

  @override
  Future<void> uploadReceivePhoto(int id, Uint8List bytes) async => calls.add('foto $id');

  @override
  Future<void> receive(int id, {int? revision, List<ReceiveLineInput> lines = const []}) async => calls.add('terima $id');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequests implements StockRequestRepository {
  String? fulfillment;
  DateTime? neededBy;

  @override
  Future<StockRequest> createRequest(
      {String? note, DateTime? neededBy, String? fulfillment, required List<Map<String, dynamic>> items}) async {
    this.fulfillment = fulfillment;
    this.neededBy = neededBy;
    return StockRequest(id: 1, branchId: 12, requestedBy: 5, status: 'submitted', fulfillment: fulfillment ?? 'delivery');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _KitchenRepo implements KitchenRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Kitchen extends KitchenDisplayNotifier {
  _Kitchen(List<KitchenOrder> orders) : super(_KitchenRepo(), 8) {
    state = KitchenDisplayState(orders: orders, loading: false, connected: true);
  }

  @override
  Future<void> start() async {}
}

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
}

Widget _app(Widget home, List<Override> overrides) => ProviderScope(
      overrides: overrides,
      child: MaterialApp(theme: AppTheme.lightTheme, home: home),
    );

KitchenOrder _jatah(int id, int queue, {String recipient = 'Diyan Saputra', int bags = 0, String status = kitchenStatusQueued}) =>
    KitchenOrder(
      id: id,
      branchId: 8,
      status: status,
      queueNo: queue,
      paymentMethod: 'allowance',
      recipientName: recipient,
      bagQty: bags,
      paidAt: DateTime.now().subtract(const Duration(minutes: 3, seconds: 10)),
      items: const [KitchenOrderItem(id: 1, name: 'Es Teh', qty: 1)],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    await initializeDateFormatting('id_ID', null);
    const codec = StandardMessageCodec();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => codec.encodeMessage(<Object?>[null]),
    );
  });

  group('K3: tenggat pick up 30 menit', () {
    final now = DateTime(2026, 12, 15, 9, 0, 40);

    test('pick up boleh 35 menit lagi, antar tetap 2 jam', () {
      expect(neededByProblem(now.add(const Duration(minutes: 40)), now, pickup: true), isNull);
      expect(neededByProblem(now.add(const Duration(minutes: 20)), now, pickup: true), contains('30 menit'));
      expect(neededByProblem(now.add(const Duration(minutes: 40)), now), contains('2 jam'));
      expect(neededByProblem(now.add(const Duration(hours: 3)), now), isNull);
    });

    test('pintasan pick up tidak pernah lebih awal dari batas', () {
      final cuts = neededByShortcuts(now, pickup: true);
      expect(cuts.map((c) => c.$1), ['30 menit lagi', '1 jam lagi', 'Besok 08.00', 'Besok 10.00']);
      for (final (label, at) in cuts) {
        expect(neededByProblem(at, now, pickup: true), isNull, reason: label);
        expect(at.minute % 5, 0, reason: label);
      }
      expect(neededByShortcuts(now).first.$1, 'Besok 08.00');
    });
  });

  group('K9 + K10: pesanan jatah', () {
    test('JSON server: nama penerima dan jumlah kantong', () {
      final o = KitchenOrder.fromJson({
        'id': 80,
        'branch_id': 8,
        'status': 'queued',
        'payment_method': 'allowance',
        'recipient_name': 'Diyan Saputra',
        'bag_qty': 2,
        'items': [],
      });
      expect([o.isAllowance, o.recipientName, o.recipientShort, o.bagQty, o.allowanceWithBag], [true, 'Diyan Saputra', 'Diyan', 2, true]);
      expect(o.paymentLabel, 'JATAH');
      expect(o.recipientLine, 'Jatah Diyan Saputra');
      expect(o.bagLabel, 'Pakai kantong plastik (2)');
      expect(o.copyWith(status: 'ready').recipientName, 'Diyan Saputra', reason: 'copyWith tidak boleh membuang nama');

      final lama = KitchenOrder.fromJson({'id': 81, 'branch_id': 8, 'status': 'queued', 'payment_method': 'allowance'});
      expect([lama.recipientLine, lama.allowanceWithBag, lama.paymentLabel], ['', false, 'JATAH']);

      final jual = KitchenOrder.fromJson({'id': 82, 'branch_id': 8, 'status': 'queued', 'payment_method': 'qris', 'bag_qty': 1});
      expect([jual.recipientLine, jual.allowanceWithBag, jual.paymentLabel], ['', false, 'QRIS'],
          reason: 'tanda kantong hanya untuk jatah');
    });

    testWidgets('pita: "#80 · Diyan · 3m" dan ikon tas hanya untuk jatah berkantong', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final kitchen = _Kitchen([
        _jatah(1, 80, bags: 1),
        _jatah(2, 81, recipient: 'Nur Hamidah'),
      ]);
      await tester.pumpWidget(ProviderScope(
        overrides: [kitchenDisplayProvider.overrideWith((ref) => kitchen)],
        child: MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(appBar: AppBar(title: const KitchenQueueStrip(), titleSpacing: 0)),
        ),
      ));
      await tester.pump();

      expect(tester.takeException(), isNull);
      expect(find.text('#80 · Diyan · 3m'), findsOneWidget);
      expect(find.text('#81 · Nur · 3m'), findsOneWidget);
      expect(find.byKey(const ValueKey('queue-chip-bag-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('queue-chip-bag-2')), findsNothing);

      await tester.tap(find.text('#80 · Diyan · 3m'));
      await tester.pumpAndSettle();
      expect(find.text('Jatah Diyan Saputra'), findsOneWidget);
      expect(find.text('Pakai kantong plastik'), findsOneWidget);
    });
  });

  group('K2: cara ambil paling atas dan wajib', () {
    testWidgets('Ajukan mati sampai Antar/Pick up dipilih; pick up 30 menit terkirim', (tester) async {
      _phone(tester);
      final repo = _FakeRequests();
      await tester.pumpWidget(_app(const StockRequestFormPage(), [
        requestableItemsProvider.overrideWith((ref) async => [
              RequestableItem(
                itemType: 'material',
                itemId: 33,
                name: 'Teh Original',
                unit: 'ml',
                warehouseQty: 20000,
                templates: [RequestableTemplate(id: 330, name: 'Pack', baseQty: 5000)],
              ),
            ]),
        stockRequestRepositoryProvider.overrideWithValue(repo),
      ]));
      await tester.pumpAndSettle();

      // Paling atas: terlihat tanpa menggulir, di atas daftar barang.
      expect(find.text('Cara ambil barang'), findsOneWidget);
      expect(tester.getTopLeft(find.text('Cara ambil barang')).dy, lessThan(tester.getTopLeft(find.text('Teh Original')).dy));
      expect(find.text('Wajib dipilih sebelum mengajukan.'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(1), '2');
      await tester.pumpAndSettle();
      final ajukan = find.widgetWithText(ElevatedButton, 'Ajukan');
      expect(tester.widget<ElevatedButton>(ajukan).onPressed, isNull, reason: 'belum memilih cara ambil');
      expect(find.text('Pilih Antar atau Pick up di atas'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('fulfillment-pickup')));
      await tester.pumpAndSettle();
      expect(tester.widget<ElevatedButton>(ajukan).onPressed, isNotNull);
      expect(find.text('Wajib dipilih sebelum mengajukan.'), findsNothing);

      await tester.scrollUntilVisible(find.widgetWithText(ChoiceChip, '30 menit lagi'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.widgetWithText(ChoiceChip, '30 menit lagi'));
      await tester.pumpAndSettle();
      expect(find.textContaining('paling cepat'), findsNothing, reason: 'pintasan pick up sah');
      await tester.tap(ajukan);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ya, kirim'));
      await tester.pumpAndSettle();
      expect(repo.fulfillment, 'pickup');
      final lead = repo.neededBy!.difference(DateTime.now());
      expect(lead.inMinutes, inInclusiveRange(34, 40));
    });
  });

  group('K7: foto terima dari galeri', () {
    testWidgets('tombol Galeri membuka galeri, foto terunggah seperti biasa', (tester) async {
      _phone(tester);
      final picker = _FakePicker();
      ImagePickerPlatform.instance = picker;
      final repo = _FakeShipments();
      await tester.pumpWidget(_app(
        ShipmentReceivePage(
          shipment: Shipment(
            id: 91,
            branchId: 12,
            stockRequestId: 50,
            status: 'shipped',
            lines: [ShipmentLine(id: 41, itemType: 'material', itemId: 4, name: 'Gula', unit: 'gram', qty: 5000)],
          ),
        ),
        [shipmentRepositoryProvider.overrideWithValue(repo)],
      ));
      await tester.pumpAndSettle();

      expect(find.text('Ambil foto'), findsOneWidget);
      await tester.enterText(find.widgetWithText(TextField, 'Jumlah diterima'), '5000');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(OutlinedButton, 'Galeri').first);
      await tester.pumpAndSettle();
      expect(picker.sources, [ImageSource.gallery]);

      await tester.tap(find.text('Terima Kiriman'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ya, terima'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['foto 91', 'terima 91']);
    });

    testWidgets('foto barang rusak juga boleh dari galeri', (tester) async {
      _phone(tester);
      final picker = _FakePicker();
      ImagePickerPlatform.instance = picker;
      await tester.pumpWidget(_app(
        ShipmentReceivePage(
          shipment: Shipment(
            id: 92,
            branchId: 12,
            stockRequestId: 51,
            status: 'shipped',
            lines: [ShipmentLine(id: 42, itemType: 'material', itemId: 4, name: 'Gula', unit: 'gram', qty: 5000)],
          ),
        ),
        [shipmentRepositoryProvider.overrideWithValue(_FakeShipments())],
      ));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Ada rusak?').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Rusak'), '100');
      await tester.pumpAndSettle();
      expect(find.text('Foto barang yang rusak (wajib)'), findsOneWidget);
      await tester.scrollUntilVisible(find.widgetWithText(OutlinedButton, 'Galeri').last, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.widgetWithText(OutlinedButton, 'Galeri').last);
      await tester.pumpAndSettle();
      expect(picker.sources, [ImageSource.gallery]);
      expect(find.text('Foto barang yang rusak (wajib)'), findsNothing, reason: 'pratinjau menggantikan tombol');
    });
  });
}
