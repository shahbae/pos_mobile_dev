import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:intl/date_symbol_data_local.dart';

import 'package:pos_mobile/core/auth/role_access.dart';
import 'package:pos_mobile/data/models/courier_notice_model.dart';
import 'package:pos_mobile/data/models/shipment_model.dart';
import 'package:pos_mobile/data/models/stock_request_model.dart';
import 'package:pos_mobile/data/repositories/shipment_repository.dart';
import 'package:pos_mobile/data/repositories/stock_request_repository.dart';
import 'package:pos_mobile/presentation/pages/shipments/shipment_receive_page.dart';
import 'package:pos_mobile/presentation/pages/stock_requests/stock_request_form_page.dart';
import 'package:pos_mobile/presentation/providers/shipment_provider.dart';
import 'package:pos_mobile/presentation/providers/stock_request_provider.dart';
import 'package:pos_mobile/presentation/widgets/courier_notice_card.dart';
import 'package:pos_mobile/theme/app_theme.dart';

// Revisi owner 8 Des, langkah 1.4 sisi app kasir: T1 (Antar / Pick up),
// R3 (foto terima wajib), T2 (kartu kurir libur besok).

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA'
  '60e6kgAAAABJRU5ErkJggg==',
);

class _FakeCamera extends ImagePickerPlatform {
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async => XFile.fromData(_png, name: 'foto.jpg', mimeType: 'image/jpeg');
}

class _FakeShipments implements ShipmentRepository {
  final List<String> calls = [];

  @override
  Future<void> uploadReceivePhoto(int id, Uint8List bytes) async => calls.add('foto $id ${bytes.length}');

  @override
  Future<void> receive(int id, {int? revision, List<ReceiveLineInput> lines = const []}) async =>
      calls.add('terima $id');

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRequests implements StockRequestRepository {
  String? fulfillment;

  @override
  Future<StockRequest> createRequest(
      {String? note, DateTime? neededBy, String? fulfillment, required List<Map<String, dynamic>> items}) async {
    this.fulfillment = fulfillment;
    return StockRequest(id: 1, branchId: 12, requestedBy: 5, status: 'submitted', fulfillment: fulfillment ?? 'delivery');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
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

Finder _page() => find.byType(Scrollable).first;

Shipment _pickupShipment() => Shipment(
  id: 91,
  branchId: 12,
  stockRequestId: 50,
  status: 'shipped',
  pickup: true,
  lines: [ShipmentLine(id: 41, itemType: 'material', itemId: 4, name: 'Gula', unit: 'gram', qty: 5000)],
);

void main() {
  setUpAll(() async => initializeDateFormatting('id_ID', null));

  group('aturan', () {
    test('permintaan & kiriman membaca pick up, kurir, dan foto', () {
      final r = StockRequest.fromJson({'id': 3, 'branch_id': 12, 'requested_by': 5, 'status': 'approved', 'fulfillment': 'pickup'});
      expect([r.isPickup, r.fulfillmentLabel], [true, 'Pick up']);
      final lama = StockRequest.fromJson({'id': 4, 'branch_id': 12, 'requested_by': 5, 'status': 'approved'});
      expect([lama.isPickup, lama.fulfillment], [false, 'delivery']);

      final s = Shipment.fromJson({
        'id': 9,
        'branch_id': 12,
        'stock_request_id': 4,
        'status': 'shipped',
        'pickup': false,
        'courier': {'id': 43, 'name': 'Budi Kurir'},
        'ship_photo_url': 'https://x/kirim.jpg',
        'receive_photo_url': '',
      });
      expect([s.courierName, s.pickup, s.shipPhotoUrl, s.receivePhotoUrl], ['Budi Kurir', false, 'https://x/kirim.jpg', null]);
    });

    test('kurir besok: off hanya bila server bilang off; kartu hanya leader', () {
      final n = CourierNotice.fromJson({'date': '2026-12-11', 'couriers': 2, 'working': 0, 'off': true, 'message': 'Besok kurir libur'});
      expect([n.couriers, n.working, n.off, n.message], [2, 0, true, 'Besok kurir libur']);
      expect(CourierNotice.fromJson({'date': '2026-12-11'}).off, isFalse);
      expect(canSeeCourierNotice(['leader']), isTrue);
      expect(canSeeCourierNotice(['kasir', 'server']), isFalse);
    });
  });

  group('layar (tema app, ukuran HP)', () {
    testWidgets('Terima kiriman: foto terima wajib, diunggah sebelum menerima', (tester) async {
      _phone(tester);
      ImagePickerPlatform.instance = _FakeCamera();
      final repo = _FakeShipments();
      await tester.pumpWidget(_app(ShipmentReceivePage(shipment: _pickupShipment()), [shipmentRepositoryProvider.overrideWithValue(repo)]));
      await tester.pumpAndSettle();

      expect(find.text('Foto barang yang diterima (wajib)'), findsOneWidget);
      expect(find.textContaining('dibawa dari gudang'), findsOneWidget, reason: 'teks khusus pick up');
      await tester.enterText(find.widgetWithText(TextField, 'Jumlah diterima'), '5000');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terima Kiriman'));
      await tester.pumpAndSettle();
      expect(find.text('Foto barang yang diterima dulu (wajib).'), findsOneWidget);
      expect(repo.calls, isEmpty);

      await tester.tap(find.text('Ambil foto'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terima Kiriman'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ya, terima'));
      await tester.pumpAndSettle();
      expect(repo.calls, ['foto 91 ${_png.length}', 'terima 91']);
    });

    testWidgets('Minta stok: pilihan Antar / Pick up ikut terkirim', (tester) async {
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

      await tester.enterText(find.byType(TextField).at(1), '2');
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Cara ambil barang'), 200, scrollable: _page());
      expect(find.text('Antar'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('fulfillment-pickup')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ajukan'));
      await tester.pumpAndSettle();
      expect(find.textContaining('diambil sendiri ke gudang (pick up)'), findsOneWidget);
      await tester.tap(find.text('Ya, kirim'));
      await tester.pumpAndSettle();
      expect(repo.fulfillment, 'pickup');
    });

    testWidgets('Kartu kurir libur besok', (tester) async {
      _phone(tester);
      await tester.pumpWidget(_app(
        const Scaffold(body: CourierNoticeBox(message: 'Besok (Jum, 11 Des) semua kurir libur. Ajukan permintaan sebagai Pick up.')),
        const [],
      ));
      await tester.pumpAndSettle();
      expect(find.text('Besok kurir libur'), findsOneWidget);
      expect(find.textContaining('Pick up'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
