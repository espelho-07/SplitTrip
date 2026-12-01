import '../enums/expense_category.dart';
import '../enums/split_type.dart';
import '../models/expense_draft.dart';
import '../models/trip_member.dart';
import 'advanced_voice_expense_parser.dart';

/// Structured result produced by [VoiceExpenseParser] for pre-filling
/// [AddExpenseView] and displaying a concise confirmation summary.
class VoiceParsedExpense {
  final int amountInPaise;
  final String title;
  final ExpenseCategory category;
  final String? paidByMemberId;
  final String? paidByName;
  final List<String> participantMemberIds;
  final SplitType splitType;
  final double confidence;
  final String rawTranscript;

  const VoiceParsedExpense({
    required this.amountInPaise,
    required this.title,
    required this.category,
    this.paidByMemberId,
    this.paidByName,
    this.participantMemberIds = const [],
    this.splitType = SplitType.equal,
    required this.confidence,
    required this.rawTranscript,
  });

  bool get isValid => amountInPaise > 0 && title.trim().isNotEmpty;

  /// Human-readable confirmation summary, e.g.
  /// `"Filled: Dinner • ₹450 • Paid by Rahul"`.
  String get summaryLabel {
    final rupeesStr = amountInPaise % 100 == 0
        ? '${amountInPaise ~/ 100}'
        : (amountInPaise / 100.0).toStringAsFixed(2);
    final payerSuffix = (paidByName != null && paidByName!.trim().isNotEmpty)
        ? ' • Paid by ${paidByName!.trim()}'
        : '';
    return 'Filled: $title • ₹$rupeesStr$payerSuffix';
  }
}

/// Accurate Voice-to-Expense structured parser for Indian English & Hinglish
/// speech commands (e.g. `"450 dinner paid by Rahul"`, `"paid 1200 for hotel stay"`,
/// `"cab 350 split equally"`, `"chai 80"`).
class VoiceExpenseParser {
  const VoiceExpenseParser._();

  static VoiceParsedExpense? parse(
    String transcript, {
    List<TripMember> members = const [],
    String? currentUserId,
    String tripCurrency = 'INR',
  }) {
    final trimmed = transcript.trim();
    if (trimmed.isEmpty) return null;

    final drafts = AdvancedVoiceExpenseParser.parse(
      trimmed,
      members: members,
      currentUserId: currentUserId,
      tripCurrency: tripCurrency,
    );
    if (drafts.isEmpty) return null;

    final draft = drafts.first;
    final cleanTitle = draft.title.trim().isNotEmpty
        ? draft.title.trim()
        : 'Expense';
    final participants = draft.participantMemberIds.isNotEmpty
        ? draft.participantMemberIds
        : members.map((m) => m.id).toList();

    return VoiceParsedExpense(
      amountInPaise: draft.amountInPaise,
      title: cleanTitle,
      category: draft.category,
      paidByMemberId: draft.payerMemberId,
      paidByName: draft.payerName,
      participantMemberIds: participants,
      splitType: draft.splitType,
      confidence: draft.confidence,
      rawTranscript: trimmed,
    );
  }

  /// Parses all clauses when the user speaks multiple expenses in one breath.
  static List<ExpenseDraft> parseAll(
    String transcript, {
    List<TripMember> members = const [],
    String? currentUserId,
    String tripCurrency = 'INR',
  }) {
    return AdvancedVoiceExpenseParser.parse(
      transcript,
      members: members,
      currentUserId: currentUserId,
      tripCurrency: tripCurrency,
    );
  }
}
