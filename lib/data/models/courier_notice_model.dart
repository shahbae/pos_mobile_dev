/// Keadaan kurir besok (GET /courier-notice, revisi owner 8 Des T2).
///
/// Bila ada kurir aktif tetapi tidak satu pun berjadwal kerja besok, leader
/// diberi tahu supaya permintaan stok untuk besok diajukan sebagai pick up.
class CourierNotice {
  final String date;
  final int couriers;
  final int working;
  final bool off;
  final String message;

  const CourierNotice({
    required this.date,
    this.couriers = 0,
    this.working = 0,
    this.off = false,
    this.message = '',
  });

  factory CourierNotice.fromJson(Map<String, dynamic> j) => CourierNotice(
        date: j['date']?.toString() ?? '',
        couriers: (j['couriers'] as num?)?.toInt() ?? 0,
        working: (j['working'] as num?)?.toInt() ?? 0,
        off: j['off'] == true,
        message: j['message']?.toString() ?? '',
      );
}
