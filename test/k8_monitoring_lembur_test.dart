import 'package:flutter_test/flutter_test.dart';
import 'package:pos_mobile/data/models/kitchen_order_model.dart';
import 'package:pos_mobile/data/models/my_day_model.dart';
import 'package:pos_mobile/presentation/providers/duty_provider.dart';

// Bug K8 (13 Des 2026): Budiarto, Juntikedokan (cabang 9). Shift 2
// 15.00–23.00 bertugas Kasir, ditambah lembur 12.00–15.00 posisi Penyaji.
// Pukul 12.47 Monitoring menulis "Tugas hari ini: Kasir" tanpa tombol Mulai
// buat/Siap. Server (CrewMayWork) sudah mendahulukan posisi lembur.

Map<String, dynamic> _shift({String duty = 'cashier', int branch = 9, String status = 'upcoming'}) => {
  'schedule_id': 77,
  'date': '2026-12-13',
  'shift_code': {
    'id': 2,
    'name': 'Shift 2',
    'short_name': 'S2',
    'kind': 'work',
    'start_time': '15:00',
    'end_time': '23:00',
  },
  'duty': duty,
  'location': {'type': 'branch', 'id': branch, 'name': 'Juntikedokan'},
  'opens_at': '2026-12-13T14:40:00+07:00',
  'starts_at': '2026-12-13T15:00:00+07:00',
  'ends_at': '2026-12-13T23:00:00+07:00',
  'status': status,
};

MyDay _day({List<Map<String, dynamic>> shifts = const [], Map<String, dynamic>? overtime}) => MyDay.fromJson({
  'date': '2026-12-13',
  'now': '2026-12-13T12:47:00+07:00',
  'checkin_open_minutes': 20,
  'shifts': shifts,
  'attendances': const [],
  'has_next_shift': true,
  'active_overtime': overtime,
}, receivedAt: DateTime.now());

Map<String, dynamic> _ot(String duty, {int branch = 9}) => {
  'id': 1,
  'duty': duty,
  'location': {'type': 'branch', 'id': branch, 'name': 'Juntikedokan'},
};

void main() {
  group('K8: posisi lembur menang selama lembur berjalan', () {
    test('shift kasir + lembur penyaji → Monitoring penyaji, POS tertutup', () {
      final day = _day(
        shifts: [_shift(duty: 'cashier')],
        overtime: _ot('server'),
      );
      expect(day.dutiesAtBranch(9), ['server']);
      expect(kitchenViewsForDuties(day.dutiesAtBranch(9)), {KitchenView.server});
      expect(cashierDutyOf(day, 9), isFalse);
    });

    test('kebalikannya: shift penyaji + lembur kasir → menu Kasir terbuka', () {
      final day = _day(
        shifts: [_shift(duty: 'server')],
        overtime: _ot('cashier'),
      );
      expect(cashierDutyOf(day, 9), isTrue);
      expect(kitchenViewsForDuties(day.dutiesAtBranch(9)), {KitchenView.cashier});
    });

    test('lembur kasir & penyaji membuka keduanya', () {
      final day = _day(
        shifts: [_shift(duty: 'server')],
        overtime: _ot('both'),
      );
      expect(kitchenViewsForDuties(day.dutiesAtBranch(9)), {KitchenView.server, KitchenView.cashier});
      expect(cashierDutyOf(day, 9), isTrue);
    });

    test('lembur di hari Libur (tanpa shift) tetap terbaca', () {
      final day = _day(overtime: _ot('server'));
      expect(cashierDutyOf(day, 9), isFalse);
      expect(kitchenViewsForDuties(day.dutiesAtBranch(9)), {KitchenView.server});
    });

    test('sesudah lembur selesai kembali ke posisi shift', () {
      final day = _day(
        shifts: [_shift(duty: 'cashier', status: 'checked_in')],
      );
      expect(day.dutiesAtBranch(9), ['cashier']);
      expect(kitchenViewsForDuties(day.dutiesAtBranch(9)), {KitchenView.cashier});
      expect(cashierDutyOf(day, 9), isTrue);
    });

    test('lembur di outlet lain tidak mengubah posisi di cabang token', () {
      final day = _day(
        shifts: [_shift(duty: 'cashier')],
        overtime: _ot('server', branch: 12),
      );
      expect(day.overtimeAtBranch(9), isNull);
      expect(cashierDutyOf(day, 9), isTrue);
      expect(cashierDutyOf(day, 12), isFalse);
    });
  });
}
