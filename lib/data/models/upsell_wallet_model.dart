// Dompet komisi up-sell (revisi owner 12 Des) — `GET /me/upsell-wallet` di
// be-pos. Nominal rupiah bulat.

int _int(dynamic v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;
DateTime? _time(dynamic v) => v == null ? null : DateTime.tryParse('$v')?.toLocal();
List<T> _rows<T>(dynamic v, T Function(Map<String, dynamic>) parse) => [
      if (v is List)
        for (final r in v)
          if (r is Map) parse(Map<String, dynamic>.from(r)),
    ];

/// Komisi yang didapat di satu periode gaji (26–25).
class UpsellWalletPeriod {
  final String from;
  final String to;
  final int units;
  final int amount;
  const UpsellWalletPeriod({required this.from, required this.to, required this.units, required this.amount});

  factory UpsellWalletPeriod.fromJson(Map<String, dynamic> j) => UpsellWalletPeriod(
        from: '${j['from'] ?? ''}',
        to: '${j['to'] ?? ''}',
        units: _int(j['units']),
        amount: _int(j['amount']),
      );
}

/// Satu pencairan: menunggu finance, sudah ditransfer, ditolak, atau batal.
class UpsellWithdrawal {
  final int id;
  final int amount;
  final String status;
  final DateTime? requestedAt;
  final DateTime? paidAt;
  final String reason;
  final String? proofUrl;

  /// Dibayar lewat slip gaji terakhir (karyawan keluar).
  final bool viaPayslip;

  const UpsellWithdrawal({
    required this.id,
    required this.amount,
    required this.status,
    this.requestedAt,
    this.paidAt,
    this.reason = '',
    this.proofUrl,
    this.viaPayslip = false,
  });

  bool get pending => status == 'pending';

  String get statusLabel => switch (status) {
        'pending' => 'Menunggu finance',
        'paid' => viaPayslip ? 'Masuk slip gaji' : 'Sudah ditransfer',
        'rejected' => 'Ditolak',
        'cancelled' => 'Dibatalkan',
        _ => status,
      };

  factory UpsellWithdrawal.fromJson(Map<String, dynamic> j) => UpsellWithdrawal(
        id: _int(j['id']),
        amount: _int(j['amount']),
        status: '${j['status'] ?? ''}',
        requestedAt: _time(j['requested_at']),
        paidAt: _time(j['paid_at']),
        reason: '${j['reason'] ?? ''}',
        proofUrl: j['proof_url']?.toString(),
        viaPayslip: j['payslip_id'] != null,
      );
}

class UpsellWallet {
  final int balance;
  final int pending;

  /// Yang bisa diajukan sekarang (saldo dikurangi yang sedang menunggu).
  final int available;
  final int minWithdrawal;
  final bool canWithdraw;
  final List<UpsellWalletPeriod> periods;
  final List<UpsellWithdrawal> withdrawals;

  const UpsellWallet({
    this.balance = 0,
    this.pending = 0,
    this.available = 0,
    this.minWithdrawal = 0,
    this.canWithdraw = false,
    this.periods = const [],
    this.withdrawals = const [],
  });

  factory UpsellWallet.fromJson(Map<String, dynamic> j) => UpsellWallet(
        balance: _int(j['balance']),
        pending: _int(j['pending']),
        available: _int(j['available']),
        minWithdrawal: _int(j['min_withdrawal']),
        canWithdraw: j['can_withdraw'] == true,
        periods: _rows(j['periods'], UpsellWalletPeriod.fromJson),
        withdrawals: _rows(j['withdrawals'], UpsellWithdrawal.fromJson),
      );
}
