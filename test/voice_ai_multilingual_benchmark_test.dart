import 'package:flutter_test/flutter_test.dart';
import 'package:kith_app/domain/engine/advanced_voice_expense_parser.dart';
import 'package:kith_app/domain/engine/expense_date_extractor.dart';
import 'package:kith_app/domain/engine/member_resolution_service.dart';
import 'package:kith_app/domain/engine/number_normalization_service.dart';
import 'package:kith_app/domain/enums/expense_category.dart';
import 'package:kith_app/domain/enums/split_type.dart';
import 'package:kith_app/domain/models/trip_member.dart';

void main() {
  group('Voice AI Engine — Number Normalization Benchmark', () {
    test('English numeral formats & fractions', () {
      expect(NumberNormalizationService.extractAmountInPaise('₹1,200'), equals(120000));
      expect(NumberNormalizationService.extractAmountInPaise('500 rs'), equals(50000));
      expect(NumberNormalizationService.extractAmountInPaise('2.5k'), equals(250000));
      expect(NumberNormalizationService.extractAmountInPaise('twelve hundred'), equals(120000));
      expect(NumberNormalizationService.extractAmountInPaise('five hundred fifty'), equals(55000));
      expect(NumberNormalizationService.extractAmountInPaise('one thousand five hundred'), equals(150000));
    });

    test('Hindi & Hinglish numeral formats & fractions', () {
      expect(NumberNormalizationService.extractAmountInPaise('teen sau pachaas'), equals(35000));
      expect(NumberNormalizationService.extractAmountInPaise('barah sau'), equals(120000));
      expect(NumberNormalizationService.extractAmountInPaise('dedh hazar'), equals(150000));
      expect(NumberNormalizationService.extractAmountInPaise('dhai hazar'), equals(250000));
      expect(NumberNormalizationService.extractAmountInPaise('saade teen hazar'), equals(350000));
      expect(NumberNormalizationService.extractAmountInPaise('saade char sau'), equals(45000));
      expect(NumberNormalizationService.extractAmountInPaise('paanch sau'), equals(50000));
      expect(NumberNormalizationService.extractAmountInPaise('5 hazar'), equals(500000));
    });

    test('Gujarati numeral formats & fractions', () {
      // Gujarati numbers: be (2), tran (3), chha/chho (6), nav (9), agiyar (11), vees (20), etc.
      expect(NumberNormalizationService.extractAmountInPaise('tran so pachaas'), equals(35000));
      expect(NumberNormalizationService.extractAmountInPaise('be hajaar paanch so'), equals(250000));
      expect(NumberNormalizationService.extractAmountInPaise('tran hajaar'), equals(300000));
      expect(NumberNormalizationService.extractAmountInPaise('dedh hajaar'), equals(150000));
      expect(NumberNormalizationService.extractAmountInPaise('adhee hajaar'), equals(250000));
      expect(NumberNormalizationService.extractAmountInPaise('saade saat so'), equals(75000));
      expect(NumberNormalizationService.extractAmountInPaise('850 rupiya'), equals(85000));
      expect(NumberNormalizationService.extractAmountInPaise('1200 roopiya'), equals(120000));
    });

    test('Participant numbers are NOT confused with expense amounts', () {
      expect(NumberNormalizationService.extractAmountInPaise('1200 rupees divided among 4 members'), equals(120000));
      expect(NumberNormalizationService.extractAmountInPaise('850 rupiya 3 janma barabar vahecho'), equals(85000));
      expect(NumberNormalizationService.extractAmountInPaise('500 ka kharcha chaaron mein'), equals(50000));
    });
  });

  group('Voice AI Engine — Member & Exclusion Resolution', () {
    final members = [
      TripMember(
        id: 'm1',
        userId: 'u1',
        displayName: 'Darpan Soni',
        role: 'admin',
        joinedAt: DateTime(2024, 1, 1),
      ),
      TripMember(
        id: 'm2',
        userId: 'u2',
        displayName: 'Rahul Sharma',
        role: 'member',
        joinedAt: DateTime(2024, 1, 1),
      ),
      TripMember(
        id: 'm3',
        userId: 'u3',
        displayName: 'Priya Patel',
        role: 'member',
        joinedAt: DateTime(2024, 1, 1),
      ),
      TripMember(
        id: 'm4',
        userId: 'u4',
        displayName: 'Sneha Shah',
        role: 'member',
        joinedAt: DateTime(2024, 1, 1),
      ),
    ];

    test('Payer Resolution across English, Hindi, and Gujarati', () {
      // Self in English
      final p1 = MemberResolutionService.resolvePayer(
        clauseLower: 'i paid 1200 for lunch',
        members: members,
        currentUserId: 'u1',
      );
      expect(p1.isSelf, isTrue);
      expect(p1.memberId, equals('m1'));

      // Third party in Hindi
      final p2 = MemberResolutionService.resolvePayer(
        clauseLower: 'rahul ne 500 diye dinner ke',
        members: members,
        currentUserId: 'u1',
      );
      expect(p2.memberId, equals('m2'));
      expect(p2.displayName, equals('Rahul Sharma'));

      // Self in Gujarati
      final p3 = MemberResolutionService.resolvePayer(
        clauseLower: 'me 850 rupiya chukavya',
        members: members,
        currentUserId: 'u1',
      );
      expect(p3.isSelf, isTrue);
      expect(p3.memberId, equals('m1'));

      // Third party in Gujarati
      final p4 = MemberResolutionService.resolvePayer(
        clauseLower: 'priya e 1500 aapiya hotel mate',
        members: members,
        currentUserId: 'u1',
      );
      expect(p4.memberId, equals('m3'));
      expect(p4.displayName, equals('Priya Patel'));
    });

    test('CRITICAL: Exclusion Parsing ("Everyone except X")', () {
      // English: "everyone except Rahul"
      final res1 = MemberResolutionService.resolveParticipants(
        clauseLower: 'split this equally between everyone except rahul',
        members: members,
        currentUserId: 'u1',
        payerMemberId: 'm1',
      );
      expect(res1, containsAll(['m1', 'm3', 'm4']));
      expect(res1, isNot(contains('m2'))); // Rahul excluded!
      expect(res1.length, equals(3));

      // Hindi: "Sabke beech divide karo Rahul ko chhodke"
      final res2 = MemberResolutionService.resolveParticipants(
        clauseLower: 'sabke beech divide karo rahul ko chhodke',
        members: members,
        currentUserId: 'u1',
        payerMemberId: 'm1',
      );
      expect(res2, containsAll(['m1', 'm3', 'm4']));
      expect(res2, isNot(contains('m2')));

      // Gujarati: "Badha vachhe barabar vahecho Priya sivay"
      final res3 = MemberResolutionService.resolveParticipants(
        clauseLower: 'badha vachhe barabar vahecho priya sivay',
        members: members,
        currentUserId: 'u1',
        payerMemberId: 'm1',
      );
      expect(res3, containsAll(['m1', 'm2', 'm4']));
      expect(res3, isNot(contains('m3'))); // Priya excluded!
      expect(res3.length, equals(3));

      // Multi-person exclusion: "everyone except Rahul and Sneha"
      final res4 = MemberResolutionService.resolveParticipants(
        clauseLower: 'divide between everyone except rahul and sneha',
        members: members,
        currentUserId: 'u1',
        payerMemberId: 'm1',
      );
      expect(res4, containsAll(['m1', 'm3']));
      expect(res4, isNot(contains('m2')));
      expect(res4, isNot(contains('m4')));
      expect(res4.length, equals(2));
    });

    test('Pair & Subset splitting across Hindi and Gujarati', () {
      // "Hum dono mein"
      final p1 = MemberResolutionService.resolveParticipants(
        clauseLower: 'hum dono mein divide karo',
        members: members,
        currentUserId: 'u1',
        payerMemberId: 'm2',
      );
      expect(p1, containsAll(['m1', 'm2']));
      expect(p1.length, equals(2));

      // Gujarati "amara banne vachhe"
      final p2 = MemberResolutionService.resolveParticipants(
        clauseLower: 'amara banne vachhe vahechi nakho',
        members: members,
        currentUserId: 'u1',
        payerMemberId: 'm3',
      );
      expect(p2, containsAll(['m1', 'm3']));
      expect(p2.length, equals(2));

      // Gujarati explicit subset "mara ane Priya vachhe"
      final p3 = MemberResolutionService.resolveParticipants(
        clauseLower: 'mara ane priya vachhe',
        members: members,
        currentUserId: 'u1',
        payerMemberId: 'm1',
      );
      expect(p3, containsAll(['m1', 'm3']));
    });
  });

  group('Voice AI Engine — Temporal Extraction & Category Classification', () {
    final fixedRef = DateTime(2024, 11, 20); // Wednesday

    test('Date extraction across Hindi, English, and Gujarati', () {
      // Hindi / English
      final yesterday = ExpenseDateExtractor.extractDate('kal raat dinner kiya', referenceDate: fixedRef);
      expect(yesterday, equals(DateTime(2024, 11, 19)));

      final parso = ExpenseDateExtractor.extractDate('parso hotel ka payment kiya', referenceDate: fixedRef);
      expect(parso, equals(DateTime(2024, 11, 18)));

      final today = ExpenseDateExtractor.extractDate('aaj subah cab li', referenceDate: fixedRef);
      expect(today, equals(DateTime(2024, 11, 20)));

      // Gujarati
      final kale = ExpenseDateExtractor.extractDate('kaale rahul sathe dinner karyu', referenceDate: fixedRef);
      expect(kale, equals(DateTime(2024, 11, 19)));

      final aaje = ExpenseDateExtractor.extractDate('aaje petrol bharavyu', referenceDate: fixedRef);
      expect(aaje, equals(DateTime(2024, 11, 20)));

      final parame = ExpenseDateExtractor.extractDate('parame riksha nu bhadu aapyu', referenceDate: fixedRef);
      expect(parame, equals(DateTime(2024, 11, 18)));
    });

    test('Compound Multi-Expense Voice Input Parsing', () {
      final text = 'Pizza ke 450 aur drinks ke 200 rupaye the';
      final drafts = AdvancedVoiceExpenseParser.parse(text);

      expect(drafts.length, equals(2));
      expect(drafts[0].amountInPaise, equals(45000));
      expect(drafts[0].category, equals(ExpenseCategory.food));
      expect(drafts[1].amountInPaise, equals(20000));
      expect(drafts[1].category, equals(ExpenseCategory.drinks));
    });

    test('Full Gujarati expense voice sentence parsing', () {
      final members = [
        TripMember(
          id: 'm1',
          userId: 'u1',
          displayName: 'Darpan Soni',
          role: 'admin',
          joinedAt: DateTime(2024, 1, 1),
        ),
        TripMember(
          id: 'm2',
          userId: 'u2',
          displayName: 'Rahul Sharma',
          role: 'member',
          joinedAt: DateTime(2024, 1, 1),
        ),
      ];

      final text = 'Kaale Rahul sathe dinner karyu 850 rupiya chukavya';
      final drafts = AdvancedVoiceExpenseParser.parse(
        text,
        members: members,
        currentUserId: 'u1',
      );

      expect(drafts.length, equals(1));
      final draft = drafts.first;
      expect(draft.amountInPaise, equals(85000));
      expect(draft.category, equals(ExpenseCategory.food));
      expect(draft.payerMemberId, equals('m1')); // Darpan paid
      expect(draft.participantMemberIds, containsAll(['m1', 'm2']));
      expect(draft.splitType, equals(SplitType.equal));
    });
  });
}
