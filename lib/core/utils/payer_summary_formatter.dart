import '../../domain/models/expense.dart';
import '../../domain/models/trip_member.dart';
import 'currency_formatter.dart';

typedef PayerContribution = ({
  String memberId,
  TripMember? member,
  String name,
  int amountInPaise,
});

TripMember? _findMemberForId(List<TripMember> members, String id) {
  if (id.isEmpty) return null;
  final direct = members.where((m) => m.id == id).firstOrNull;
  if (direct != null) return direct;
  final byUser = members
      .where((m) => m.userId.isNotEmpty && m.userId == id)
      .firstOrNull;
  if (byUser != null) return byUser;
  return members.where((m) => m.mergedIntoMemberId == id).firstOrNull;
}

/// Resolves all contributing payer entries for [expense] in integer paise.
/// Never drops multi-payer maps (`paidByMap`) with 2+ positive entries.
List<PayerContribution> resolvePayerEntries(
  Expense expense,
  List<TripMember> members,
) {
  final map = expense.paidByMap;
  if (map != null && map.isNotEmpty) {
    final entries = <PayerContribution>[];
    for (final entry in map.entries) {
      if (entry.value <= 0) continue;
      final member = _findMemberForId(members, entry.key);
      final name = (member != null && member.displayName.trim().isNotEmpty)
          ? member.displayName.trim()
          : 'Friend';
      entries.add((
        memberId: entry.key,
        member: member,
        name: name,
        amountInPaise: entry.value,
      ));
    }
    if (entries.isNotEmpty) return entries;
  }

  final member = _findMemberForId(members, expense.paidById);
  final name = (member != null && member.displayName.trim().isNotEmpty)
      ? member.displayName.trim()
      : 'Friend';
  return [
    (
      memberId: expense.paidById,
      member: member,
      name: name,
      amountInPaise: expense.amountInPaise,
    ),
  ];
}

/// Formats compact payer text for `Recent Spending` and `Spending` tab rows:
/// - Single payer: `"Paid by You"` or `"Paid by Darpan"`
/// - 2 payers: `"Paid by Darpan (₹100) & Meet (₹100)"` (always uses real names)
/// - 3+ payers: `"Paid by Darpan, Meet & +N more"`
String formatPayerSummary(
  Expense expense,
  List<TripMember> members,
  String currentUserId, {
  String currencyCode = 'INR',
  String selfLabel = 'You',
}) {
  final entries = resolvePayerEntries(expense, members);
  if (entries.isEmpty) return 'Paid by Friend';

  if (entries.length == 1) {
    final single = entries.first;
    final isSelf = single.member?.userId == currentUserId ||
        single.member?.id == currentUserId ||
        single.memberId == currentUserId;
    return 'Paid by ${isSelf ? selfLabel : single.name}';
  }

  if (entries.length == 2) {
    final a = entries[0];
    final b = entries[1];
    final aAmt = CurrencyFormatter.formatPaise(a.amountInPaise, currencyCode: currencyCode);
    final bAmt = CurrencyFormatter.formatPaise(b.amountInPaise, currencyCode: currencyCode);
    return 'Paid by ${a.name} ($aAmt) & ${b.name} ($bAmt)';
  }

  final extra = entries.length - 2;
  return 'Paid by ${entries[0].name}, ${entries[1].name} & +$extra more';
}

/// Returns true when every participant's paid amount equals their split share
/// (i.e., net debt across the expense is exactly 0 paise).
bool isExpenseNetZero(Expense expense, List<TripMember> members) {
  final netByCanonicalId = <String, int>{};

  String canonical(String rawId) {
    final m = _findMemberForId(members, rawId);
    return m?.id ?? rawId;
  }

  for (final p in resolvePayerEntries(expense, members)) {
    final cid = canonical(p.memberId);
    netByCanonicalId[cid] = (netByCanonicalId[cid] ?? 0) + p.amountInPaise;
  }
  for (final s in expense.splits) {
    final cid = canonical(s.memberId);
    netByCanonicalId[cid] = (netByCanonicalId[cid] ?? 0) - s.amountInPaise;
  }
  return netByCanonicalId.values.every((v) => v == 0);
}
