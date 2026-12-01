import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/core/services/voice_speech_service.dart';
import 'package:kith_app/domain/engine/voice_expense_parser.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/trip_member.dart';

void main() {
  group('VoiceExpenseParser (Indian English & Hinglish)', () {
    final members = [
      TripMember(
        id: 'mbr_darpan',
        userId: 'usr_darpan',
        displayName: 'Darpan',
        role: 'creator',
        joinedAt: DateTime(2026, 11, 30),
      ),
      TripMember(
        id: 'mbr_rahul',
        userId: 'usr_rahul',
        displayName: 'Rahul',
        role: 'member',
        joinedAt: DateTime(2026, 11, 30),
      ),
    ];

    test('1. Parses "450 dinner paid by Rahul" into exact integer paise, category, payer & summary', () {
      final parsed = VoiceExpenseParser.parse(
        '450 dinner paid by Rahul',
        members: members,
        currentUserId: 'usr_darpan',
      );

      expect(parsed, isNotNull);
      expect(parsed!.amountInPaise, equals(45000));
      expect(parsed.category, equals(ExpenseCategory.food));
      expect(parsed.paidByMemberId, equals('mbr_rahul'));
      expect(parsed.paidByName, equals('Rahul'));
      expect(parsed.title.toLowerCase(), contains('dinner'));
      expect(parsed.summaryLabel, contains('₹450'));
      expect(parsed.summaryLabel, contains('Paid by Rahul'));
    });

    test('2. Parses "paid 1200 for hotel stay" and "hotel stay 3500" accurately', () {
      final p1 = VoiceExpenseParser.parse(
        'paid 1200 for hotel stay',
        members: members,
        currentUserId: 'usr_darpan',
      );
      expect(p1, isNotNull);
      expect(p1!.amountInPaise, equals(120000));
      expect(p1.category, equals(ExpenseCategory.stay));

      final p2 = VoiceExpenseParser.parse(
        'hotel stay 3500',
        members: members,
        currentUserId: 'usr_darpan',
      );
      expect(p2, isNotNull);
      expect(p2!.amountInPaise, equals(350000));
      expect(p2.category, equals(ExpenseCategory.stay));
    });

    test('3. Parses "cab 350 split equally", "auto 120", "chai 80", and currency words', () {
      final cab = VoiceExpenseParser.parse(
        'cab 350 split equally',
        members: members,
        currentUserId: 'usr_darpan',
      );
      expect(cab, isNotNull);
      expect(cab!.amountInPaise, equals(35000));
      expect(cab.category, equals(ExpenseCategory.transport));
      expect(cab.splitType, equals(SplitType.equal));
      expect(cab.participantMemberIds, containsAll(['mbr_darpan', 'mbr_rahul']));

      final auto = VoiceExpenseParser.parse(
        'auto 120',
        members: members,
        currentUserId: 'usr_darpan',
      );
      expect(auto, isNotNull);
      expect(auto!.amountInPaise, equals(12000));
      expect(auto.category, equals(ExpenseCategory.transport));

      final chai = VoiceExpenseParser.parse(
        'chai 80',
        members: members,
        currentUserId: 'usr_darpan',
      );
      expect(chai, isNotNull);
      expect(chai!.amountInPaise, equals(8000));
      expect(chai.category, equals(ExpenseCategory.drinks));

      final bucks = VoiceExpenseParser.parse(
        '500 bucks snacks',
        members: members,
        currentUserId: 'usr_darpan',
      );
      expect(bucks, isNotNull);
      expect(bucks!.amountInPaise, equals(50000));

      final words = VoiceExpenseParser.parse(
        'two hundred rupees coffee',
        members: members,
        currentUserId: 'usr_darpan',
      );
      expect(words, isNotNull);
      expect(words!.amountInPaise, equals(20000));
    });

    test('4. VoiceSpeechService configures 2s silence auto-stop & 25s listen timeout', () {
      expect(VoiceSpeechService.defaultPauseFor, equals(const Duration(seconds: 2)));
      expect(VoiceSpeechService.defaultListenFor, equals(const Duration(seconds: 25)));
      final service = VoiceSpeechService();
      expect(service.isListening, isFalse);
      expect(service.voiceState, equals(VoiceInputState.idle));
      service.dispose();
    });
  });
}
