import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_mobile/theme/app_theme.dart';
import 'package:pos_mobile/data/models/allowance_model.dart';
import 'package:pos_mobile/presentation/providers/allowance_provider.dart';
import 'package:pos_mobile/presentation/widgets/allowance_recipient_sheet.dart';

// Owner mendapat jatah harian tanpa absen (permintaan owner, 20 Des 2026).
void main() {
  test('penerima owner dari server terbaca, server lama tetap jalan', () {
    final owner = AllowanceRecipient.fromJson(
        {'user_id': 1, 'name': 'Admin', 'balance': 20000, 'location_name': '', 'at_this_branch': true, 'is_owner': true});
    expect(owner.origin, 'Owner');
    final crew = AllowanceRecipient.fromJson({'user_id': 6, 'name': 'Aenah', 'balance': 20000, 'at_this_branch': true});
    expect(crew.isOwner, isFalse);
    expect(crew.origin, 'Absen di sini');
  });

  test('keterangan saldo owner tidak menyebut absen masuk', () {
    MyAllowance saldo(String kind) => MyAllowance.fromJson({
          'date': '2026-12-21',
          'balance': 20000,
          'entries': [
            {'kind': kind, 'amount': 20000},
          ],
        });
    expect(saldo('owner').entries.single.label, 'Jatah harian owner');
    expect(saldo('owner').sourceNote, contains('tanpa absen'));
    expect(saldo('shift').sourceNote, contains('absen masuk dan lembur'));
  });

  testWidgets('owner tampil di daftar penerima tanpa dicari', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    AllowanceRecipient? picked;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        allowanceRecipientsProvider.overrideWith((ref) async => const [
              AllowanceRecipient(userId: 6, name: 'Aenah', balance: 20000, atThisBranch: true),
              AllowanceRecipient(userId: 1, name: 'Admin', balance: 20000, atThisBranch: true, isOwner: true),
              AllowanceRecipient(userId: 7, name: 'Udin', balance: 20000, locationName: 'Gudang Pusat'),
            ]),
      ],
      child: MaterialApp(
        theme: AppTheme.lightTheme,
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async => picked = await showAllowanceRecipientPicker(context),
              child: const Text('buka'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
    expect(find.text('Admin'), findsOneWidget);
    expect(find.text('Owner'), findsOneWidget);
    expect(find.text('Absen di sini'), findsOneWidget);
    expect(find.text('Udin'), findsNothing);
    await tester.tap(find.text('Admin'));
    await tester.pumpAndSettle();
    expect(picked?.userId, 1);
  });
}
