import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:pos_mobile/core/auth/role_access.dart';
import 'package:pos_mobile/data/models/courier_notice_model.dart';
import 'package:pos_mobile/data/services/api_provider.dart';
import 'package:pos_mobile/presentation/providers/auth_provider.dart';
import 'package:pos_mobile/theme/app_theme.dart';

/// Kurir besok (revisi owner 8 Des T2). Galat apa pun = tidak ada kartu:
/// kartu ini sekadar pengingat, bukan penghalang kerja.
final courierNoticeProvider = FutureProvider.autoDispose<CourierNotice?>((ref) async {
  try {
    final res = await ref.watch(apiProvider).dio.get('/courier-notice');
    final data = res.data is Map ? res.data['data'] : null;
    if (data is! Map) return null;
    return CourierNotice.fromJson(Map<String, dynamic>.from(data));
  } catch (_) {
    return null;
  }
});

/// Kartu Beranda leader: "Besok kurir libur — ajukan pick up". Hanya muncul
/// saat semua kurir tidak bekerja besok.
class CourierNoticeCard extends ConsumerWidget {
  const CourierNoticeCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final held = ref.watch(authProvider).held;
    if (!canSeeCourierNotice(held)) return const SizedBox.shrink();
    final n = ref.watch(courierNoticeProvider).valueOrNull;
    if (n == null || !n.off) return const SizedBox.shrink();
    return CourierNoticeBox(message: n.message);
  }
}

/// Isi kartu, dipisah supaya bisa dites tanpa jaringan.
class CourierNoticeBox extends StatelessWidget {
  final String message;
  const CourierNoticeBox({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    final color = Colors.orange.shade800;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(Icons.local_shipping_outlined, color: color),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Besok kurir libur',
                      style: TextStyle(fontWeight: FontWeight.w900, color: AppTheme.textPrimary)),
                  const SizedBox(height: 2),
                  Text(
                    message.isNotEmpty
                        ? message
                        : 'Tidak ada kurir yang masuk besok. Ajukan permintaan stok sebagai Pick up.',
                    style: const TextStyle(fontSize: 13, color: AppTheme.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
