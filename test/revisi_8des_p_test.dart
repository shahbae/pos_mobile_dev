import 'package:flutter_test/flutter_test.dart';
import 'package:pos_mobile/core/auth/role_access.dart';
import 'package:pos_mobile/data/models/dashboard_operational_model.dart';
import 'package:pos_mobile/data/models/sop_model.dart';
import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/models/kpi_model.dart';
import 'package:pos_mobile/data/models/product_model.dart';
import 'package:pos_mobile/presentation/pages/dashboard/tabs/home_tab.dart';
import 'package:pos_mobile/presentation/providers/pickup_print_provider.dart';

DashboardOperationalChartPoint _pt(DateTime t, {int tx = 0, String rev = '0'}) =>
    DashboardOperationalChartPoint.fromJson({
      'time': t.toIso8601String(),
      'revenue_total': rev,
      'transactions': tx,
    });

void main() {
  group('P5 audit tanpa absen', () {
    test('leader, SPV, owner bebas; kru tidak', () {
      expect(canAuditWithoutCheckIn(['leader']), isTrue);
      expect(canAuditWithoutCheckIn(['supervisor']), isTrue);
      expect(canAuditWithoutCheckIn(['owner']), isTrue);
      expect(canAuditWithoutCheckIn(['karyawan', 'leader']), isTrue);
      expect(canAuditWithoutCheckIn(['karyawan']), isFalse);
      expect(canAuditWithoutCheckIn(['finance']), isFalse);
    });
  });

  group('P6 SOP leader', () {
    test('audience dibaca, bawaan all', () {
      expect(Sop.fromJson({'id': 1, 'title': 'A', 'file_url': 'x'}).forLeader, isFalse);
      expect(Sop.fromJson({'id': 1, 'title': 'A', 'file_url': 'x', 'audience': 'leader'}).forLeader, isTrue);
      expect(Sop.fromJson({'id': 1, 'title': 'A', 'file_url': 'x', 'audience': 'aneh'}).audience, 'all');
    });
  });

  group('P8 grafik per 15 menit', () {
    test('label interval', () {
      expect(chartIntervalLabel('15min'), 'per 15 menit');
      expect(chartIntervalLabel('hour'), 'per jam');
      expect(chartIntervalLabel('3hour'), 'per 3 jam');
    });

    test('96 titik dipangkas dari sebelum penjualan pertama sampai jam berjalan', () {
      final day = DateTime(2026, 12, 9);
      final pts = [
        for (var i = 0; i < 96; i++)
          _pt(day.add(Duration(minutes: 15 * i)), tx: (i == 30 || i == 33) ? 2 : 0, rev: (i == 30 || i == 33) ? '20000' : '0'),
      ];
      final now = day.add(const Duration(hours: 9, minutes: 5)); // titik 36
      final got = trimChartPoints(pts, now);
      expect(got.first.time, day.add(const Duration(minutes: 15 * 29)));
      expect(got.last.time, day.add(const Duration(minutes: 15 * 36)));
    });

    test('tanpa penjualan = kosong; grafik pendek tidak diubah', () {
      final day = DateTime(2026, 12, 9);
      final pts = [for (var i = 0; i < 96; i++) _pt(day.add(Duration(minutes: 15 * i)))];
      expect(trimChartPoints(pts, day), isEmpty);
      final short = [for (var i = 0; i < 8; i++) _pt(day.add(Duration(hours: 3 * i)))];
      expect(trimChartPoints(short, day).length, 8);
    });
  });

  group('W11 nota web', () {
    test('kepala WEB PICKUP P012 + nama + jam ambil', () {
      final o = KitchenOrder.fromJson({
        'id': 9,
        'branch_id': 1,
        'invoice_no': 'INV-1',
        'status': 'preparing',
        'source': 'web_pickup',
        'customer_name': 'Budi',
        'items': [],
        'pickup': {'id': 3, 'order_no': 'P012', 'customer_name': 'Budi', 'pickup_at': '2026-12-09T12:30:00+07:00'},
      });
      expect(webPickupBanner(o), 'WEB PICKUP P012');
      final lines = webPickupBannerLines(o);
      expect(lines.first, 'Budi');
      expect(lines.last, startsWith('Ambil '));
    });
  });

  group('T4 komisi up-sell', () {
    test('produk membaca 🔥 komisi dan ⭐ upsell; tetap ikut saat ketersediaan diganti', () {
      final p = Product.fromJson({
        'id': 2, 'name': 'Green tea', 'purchase_price': '0', 'selling_price': '6000',
        'is_upsell': true, 'upsell_commission': 1000,
      });
      expect(p.isUpsell, isTrue);
      expect(p.upsellCommission, 1000);
      final off = p.withReadiness(productReady: false);
      expect(off.upsellCommission, 1000);
      expect(off.isUpsell, isTrue);
      expect(Product.fromJson({'id': 1, 'name': 'X', 'purchase_price': '0', 'selling_price': '1'}).upsellCommission, 0);
    });

    test('komisi bulan ini dibaca', () {
      final m = MyUpsellCommission.fromJson({'period': '2026-12', 'from': '2026-11-26', 'to': '2026-12-25', 'units': 3, 'amount': 3000});
      expect(m.amount, 3000);
      expect(m.units, 3);
      expect(m.transferred, isFalse);
    });
  });
}
