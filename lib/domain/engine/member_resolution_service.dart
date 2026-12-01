import '../enums/split_type.dart';
import '../models/trip_member.dart';

/// Result of resolving a payer entity from spoken text against trip members.
class ResolvedPayer {
  final String? memberId;
  final String? displayName;
  final bool isAmbiguous;
  final List<TripMember> candidatePayers;
  final bool isSelf;
  final String? rawPayerToken;

  const ResolvedPayer({
    this.memberId,
    this.displayName,
    this.isAmbiguous = false,
    this.candidatePayers = const [],
    this.isSelf = false,
    this.rawPayerToken,
  });

  const ResolvedPayer.self({
    required this.memberId,
    required this.displayName,
  })  : isAmbiguous = false,
        candidatePayers = const [],
        isSelf = true,
        rawPayerToken = 'self';

  const ResolvedPayer.unresolved({this.rawPayerToken})
      : memberId = null,
        displayName = null,
        isAmbiguous = false,
        candidatePayers = const [],
        isSelf = false;

  const ResolvedPayer.ambiguous({
    required this.candidatePayers,
    this.rawPayerToken,
  })  : memberId = null,
        displayName = null,
        isAmbiguous = true,
        isSelf = false;
}

/// Service that matches spoken names and group splitting phrases
/// against live trip members with phonetic and fuzzy tolerance.
class MemberResolutionService {
  const MemberResolutionService._();

  /// Resolves who paid for the expense from spoken text.
  static ResolvedPayer resolvePayer({
    required String clauseLower,
    required List<TripMember> members,
    required String? currentUserId,
  }) {
    // 1. Identify current user's member object
    final selfMember = members.where((m) => m.userId == currentUserId).firstOrNull ??
        (currentUserId != null && currentUserId.isNotEmpty
            ? members.where((m) => m.id == currentUserId).firstOrNull
            : null) ??
        members.firstOrNull;

    // 2. Identify candidate self and third-party payer positions
    final selfRegex = RegExp(
      r'\b(?:maine|humne|i\s+paid|i\s+spent|my\s+payment|mera\s+payment|mere\s+taraf\s+se|'
      r'paid\s+by\s+me|maine\s+pay\s+kiya|maine\s+diye|maine\s+bhara|i\s+gave|'
      r'mara\s+taraf\s+thi|me\s+pay\s+karyu|me\s+kharch\s+karyo)\b|'
      r'\b(?:me|hu)\b.*?\b(?:chukavya|aapyi|aapiya|aapya|bharya|didha)\b',
    );
    final selfMatch = selfRegex.firstMatch(clauseLower);

    final paidByMatch = RegExp(
      r'\bpaid\s+by\s+([a-zA-Z]+)\b',
      caseSensitive: false,
    ).firstMatch(clauseLower);

    final payerRegex = RegExp(
      r'\b([a-zA-Z]+)\s+(?:ne|e|ae|paid|diye|gave|spent|bhara|bheje|chuka|dediye|chukavya|aapyi|aapiya|bharya|didha|karyu)\b',
      caseSensitive: false,
    );
    final thirdPartyMatch = (paidByMatch != null &&
            paidByMatch.group(1)?.toLowerCase() != 'me' &&
            paidByMatch.group(1)?.toLowerCase() != 'myself')
        ? paidByMatch
        : payerRegex.firstMatch(clauseLower);

    const nonPayerWords = {
      'maine', 'i', 'mera', 'humne', 'we', 'me', 'mara', 'hu',
      'dinner', 'lunch', 'breakfast', 'nashto', 'nasta', 'nashta', 'khana', 'food',
      'hotel', 'room', 'cab', 'taxi', 'auto', 'riksha', 'rickshaw', 'train', 'flight',
      'ticket', 'tickets', 'petrol', 'fuel', 'toll', 'fastag', 'bhadu',
      'payment', 'kharcha', 'kharcho', 'bill', 'rupiya', 'rupees', 'rs', 'inr',
    };

    String? thirdPartyToken;
    if (thirdPartyMatch != null && thirdPartyMatch.group(1) != null) {
      final token = thirdPartyMatch.group(1)!.trim().toLowerCase();
      if (!nonPayerWords.contains(token)) {
        // Ensure not marked as a companion (e.g. "Rahul sathe" or "Rahul ke saath")
        if (!clauseLower.contains('$token sathe') && !clauseLower.contains('$token ke saath')) {
          thirdPartyToken = token;
        }
      }
    }

    // If both self and third-party markers exist, the one occurring earlier takes precedence
    if (thirdPartyToken != null && selfMatch != null) {
      if (thirdPartyMatch!.start < selfMatch.start) {
        return _matchMemberByName(thirdPartyToken, members, selfMember);
      } else if (selfMember != null) {
        return ResolvedPayer.self(
          memberId: selfMember.id,
          displayName: selfMember.displayName,
        );
      }
    }

    if (thirdPartyToken != null) {
      return _matchMemberByName(thirdPartyToken, members, selfMember);
    }

    if (selfMatch != null && selfMember != null) {
      return ResolvedPayer.self(
        memberId: selfMember.id,
        displayName: selfMember.displayName,
      );
    }

    // Default: If no third-party payer was explicitly identified, assume self payment
    if (selfMember != null) {
      return ResolvedPayer.self(
        memberId: selfMember.id,
        displayName: selfMember.displayName,
      );
    }

    return const ResolvedPayer.unresolved();
  }

  /// Resolves the list of participant member IDs based on spoken text.
  static List<String> resolveParticipants({
    required String clauseLower,
    required List<TripMember> members,
    required String? currentUserId,
    required String? payerMemberId,
  }) {
    if (members.isEmpty) return const [];

    final selfMember = members.where((m) => m.userId == currentUserId).firstOrNull ??
        members.firstOrNull;

    // 0. Extract explicit exclusions ("except Rahul", "Rahul ko chhodke", "Priya sivay", "without Rahul")
    final excludedIds = _extractExcludedMemberIds(clauseLower, members);

    // 1. Check for explicit universal markers ("sabke liye", "for all", "badha vachhe", etc.)
    final isUniversal = RegExp(
      r'\b(?:sabke\s+liye|sabka|sabke|for\s+everyone|for\s+all|all\s+members|'
      r'sab\s+log|sab\s+mein|sabke\s+beech|hum\s+sab|hum\s+sabke|together|'
      r'badha\s+ma|badha\s+mate|badha\s+vachhe|badha\s+loko\s+ma|badha\s+ma\s+barabar|sau\s+ma)\b',
    ).hasMatch(clauseLower);

    if (isUniversal) {
      if (excludedIds.isNotEmpty) {
        final filtered = members.map((m) => m.id).where((id) => !excludedIds.contains(id)).toList();
        return filtered.isNotEmpty ? filtered : members.map((m) => m.id).toList();
      }
      return members.map((m) => m.id).toList();
    }

    // 2. Check for explicit subset phrases:
    // Patterns with high precedence: "for me and X", "mere aur X ke beech", "between X and Y"
    final subsetPatterns = [
      RegExp(r'\b(?:for\s+me\s+and|mere\s+aur|mara\s+ane|me\s+ane)\s+([a-zA-Z\s,&]+)', caseSensitive: false),
      RegExp(r'\b(?:between)\s+([a-zA-Z\s,&]+)', caseSensitive: false),
      RegExp(r'\b([a-zA-Z\s,&]+)\s+(?:vachhe|ke\s+beech)\b', caseSensitive: false),
      RegExp(r'\b(?:sirf)\s+([a-zA-Z\s,&]+)', caseSensitive: false),
      RegExp(r'\b(?:for)\s+([a-zA-Z\s,&]+)\s+only\b', caseSensitive: false),
    ];

    for (final pattern in subsetPatterns) {
      final match = pattern.firstMatch(clauseLower);
      if (match != null && match.group(1) != null) {
        String namesString = match.group(1)!.trim();
        // Strip trailing conjunctions, postpositions, and instructions
        namesString = namesString.replaceAll(
          RegExp(r'\s+(?:ke\s+beech|ke\s+andar|mein|me|vachhe|among|between|split|divide|karo|kar\s+do|vahecho|vahechi\s+nakho|bhi|only)\b.*$', caseSensitive: false),
          '',
        );
        final tokens = namesString
            .split(RegExp(r'[,&]|\band\b|\baur\b|\bane\b'))
            .map((t) => t.trim().toLowerCase())
            .where((t) => t.isNotEmpty)
            .toList();

        final resolvedIds = <String>{};

        if (clauseLower.contains('mere') ||
            clauseLower.contains('me and') ||
            clauseLower.contains('for me') ||
            clauseLower.contains('mara ane') ||
            clauseLower.contains('me ane')) {
          if (selfMember != null) {
            resolvedIds.add(selfMember.id);
          }
        }

        for (final t in tokens) {
          if (t == 'me' || t == 'mere' || t == 'mera' || t == 'i' || t == 'mara') {
            if (selfMember != null) resolvedIds.add(selfMember.id);
            continue;
          }
          if (t == 'all' || t == 'everyone' || t == 'sab' || t == 'badha') {
            final allIds = members.map((m) => m.id).toList();
            if (excludedIds.isNotEmpty) {
              final filtered = allIds.where((id) => !excludedIds.contains(id)).toList();
              return filtered.isNotEmpty ? filtered : allIds;
            }
            return allIds;
          }

          final matched = _findSingleMember(t, members);
          if (matched != null) {
            resolvedIds.add(matched.id);
          }
        }

        if (resolvedIds.isNotEmpty) {
          if (excludedIds.isNotEmpty) {
            resolvedIds.removeWhere((id) => excludedIds.contains(id));
          }
          if (resolvedIds.isNotEmpty) {
            return resolvedIds.toList();
          }
        }
      }
    }

    // 3. Check for "hum dono mein" / "beu vachhe" (Self + Payer, or first 2 members)
    if (RegExp(r'\b(?:hum\s+dono|both\s+of\s+us|dono\s+mein|beu\s+ma|beu\s+vachhe|banne\s+vachhe|amne\s+banne\s+ne|amara\s+banne\s+vachhe)\b')
        .hasMatch(clauseLower)) {
      final ids = <String>{};
      if (selfMember != null) ids.add(selfMember.id);
      if (payerMemberId != null && payerMemberId.isNotEmpty) ids.add(payerMemberId);
      if (ids.length < 2 && members.length >= 2) {
        for (final m in members) {
          ids.add(m.id);
          if (ids.length == 2) break;
        }
      }
      if (excludedIds.isNotEmpty) {
        ids.removeWhere((id) => excludedIds.contains(id));
      }
      return ids.toList();
    }

    // 3.5 Check for companion phrases e.g. "Rahul sathe", "Rahul ke saath" (Self + Companion)
    final companionMatch = RegExp(
      r'\b([a-zA-Z]+)\s+(?:sathe|ke\s+saath)\b',
      caseSensitive: false,
    ).firstMatch(clauseLower);
    if (companionMatch != null && companionMatch.group(1) != null) {
      final companionToken = companionMatch.group(1)!.trim().toLowerCase();
      final companion = _findSingleMember(companionToken, members);
      if (companion != null) {
        final ids = <String>{};
        if (selfMember != null) ids.add(selfMember.id);
        ids.add(companion.id);
        if (excludedIds.isNotEmpty) {
          ids.removeWhere((id) => excludedIds.contains(id));
        }
        return ids.toList();
      }
    }

    // 4. If an exclusion was detected without explicit subset, subtract from all members
    if (excludedIds.isNotEmpty) {
      final remaining = members.map((m) => m.id).where((id) => !excludedIds.contains(id)).toList();
      if (remaining.isNotEmpty) {
        return remaining;
      }
    }

    // Default: If no explicit restriction was mentioned, all trip members participate
    return members.map((m) => m.id).toList();
  }

  /// Extracts excluded member IDs from English, Hindi, and Gujarati phrasing.
  static Set<String> _extractExcludedMemberIds(String clauseLower, List<TripMember> members) {
    final excludedIds = <String>{};
    if (members.isEmpty) return excludedIds;

    // Pattern 1: English "except X", "excluding X", "without X", "leave out X"
    final engMatch = RegExp(
      r'\b(?:except|excluding|without|leave\s+out)\s+([a-zA-Z\s,&]+)',
      caseSensitive: false,
    ).firstMatch(clauseLower);
    if (engMatch != null && engMatch.group(1) != null) {
      _collectMemberTokens(engMatch.group(1)!, members, excludedIds);
    }

    // Pattern 2: Postfix Hindi & Gujarati: "[Name] ko chhodke", "[Name] sivay", "[Name] vagar", "[Name] ke alawa"
    final postfixMatch = RegExp(
      r'\b([a-zA-Z]+(?:\s+(?:aur|and|ane|,|&)\s+[a-zA-Z]+)?)\s+(?:ko\s+chhodke|ko\s+chhod\s+ke|ke\s+alawa|ke\s+bina|sivay|sivaay|vagar)\b',
      caseSensitive: false,
    ).firstMatch(clauseLower);
    if (postfixMatch != null && postfixMatch.group(1) != null) {
      _collectMemberTokens(postfixMatch.group(1)!, members, excludedIds);
    }

    // Pattern 3: Prefix Hindi & Gujarati "bina [Name]", "chhodke [Name]", "sivay [Name]", "vagar [Name]"
    final prefixMatch = RegExp(
      r'\b(?:bina|chhodke|chhod\s+ke|sivay|sivaay|vagar)\s+([a-zA-Z]+(?:\s+(?:aur|and|ane|,|&)\s+[a-zA-Z]+)?)',
      caseSensitive: false,
    ).firstMatch(clauseLower);
    if (prefixMatch != null && prefixMatch.group(1) != null) {
      _collectMemberTokens(prefixMatch.group(1)!, members, excludedIds);
    }

    return excludedIds;
  }

  static void _collectMemberTokens(String rawNames, List<TripMember> members, Set<String> targetSet) {
    final cleaned = rawNames.replaceAll(
      RegExp(r'\s+(?:ko|ke|ne|split|divide|karo|kar\s+do|bhi|vahecho|vahechi\s+nakho|barabar|please)\b.*$', caseSensitive: false),
      '',
    );
    final tokens = cleaned
        .split(RegExp(r'[,&]|\band\b|\baur\b|\bane\b'))
        .map((t) => t.trim().toLowerCase())
        .where((t) => t.isNotEmpty)
        .toList();

    for (final t in tokens) {
      final matched = _findSingleMember(t, members);
      if (matched != null) {
        targetSet.add(matched.id);
      }
    }
  }

  /// Determines the split type from spoken language.
  static SplitType resolveSplitType(String clauseLower) {
    if (RegExp(r'\b(?:percentage|percent|pratishat|takao)\b').hasMatch(clauseLower)) {
      return SplitType.percentage;
    }
    if (RegExp(r'\b(?:shares|hisse|hissa|bhag)\b').hasMatch(clauseLower)) {
      return SplitType.shares;
    }
    // "equally", "barabar", "aadha aadha", "half half", "barabar vahecho", "sarikhe hisse"
    return SplitType.equal;
  }

  /// Matches a candidate name token against trip members.
  static ResolvedPayer _matchMemberByName(
    String queryToken,
    List<TripMember> members,
    TripMember? selfMember,
  ) {
    if (members.isEmpty) {
      return ResolvedPayer.unresolved(rawPayerToken: queryToken);
    }

    final query = queryToken.toLowerCase().trim();

    // 1. Exact or first-name match (e.g. "Rahul" matches "Rahul" and "Rahul Patel")
    final nameMatches = members.where((m) {
      final name = m.displayName.toLowerCase().trim();
      return name == query || name.startsWith('$query ');
    }).toList();

    if (nameMatches.length == 1) {
      return ResolvedPayer(
        memberId: nameMatches.first.id,
        displayName: nameMatches.first.displayName,
        isSelf: selfMember?.id == nameMatches.first.id,
        rawPayerToken: queryToken,
      );
    } else if (nameMatches.length > 1) {
      return ResolvedPayer.ambiguous(
        candidatePayers: nameMatches,
        rawPayerToken: queryToken,
      );
    }

    // 2. Substring match
    final substringMatches = members.where((m) {
      return m.displayName.toLowerCase().contains(query);
    }).toList();

    if (substringMatches.length == 1) {
      return ResolvedPayer(
        memberId: substringMatches.first.id,
        displayName: substringMatches.first.displayName,
        isSelf: selfMember?.id == substringMatches.first.id,
        rawPayerToken: queryToken,
      );
    } else if (substringMatches.length > 1) {
      return ResolvedPayer.ambiguous(
        candidatePayers: substringMatches,
        rawPayerToken: queryToken,
      );
    }

    // 4. Fuzzy Levenshtein match (distance <= 2 for slight STT errors like "Neel" vs "Neil")
    TripMember? bestFuzzy;
    int bestDist = 3;

    for (final m in members) {
      final firstName = m.displayName.toLowerCase().split(' ').first;
      final dist = _levenshtein(query, firstName);
      if (dist < bestDist && dist <= 2) {
        bestDist = dist;
        bestFuzzy = m;
      }
    }

    if (bestFuzzy != null) {
      return ResolvedPayer(
        memberId: bestFuzzy.id,
        displayName: bestFuzzy.displayName,
        isSelf: selfMember?.id == bestFuzzy.id,
        rawPayerToken: queryToken,
      );
    }

    return ResolvedPayer.unresolved(rawPayerToken: queryToken);
  }

  static TripMember? _findSingleMember(String queryToken, List<TripMember> members) {
    final query = queryToken.toLowerCase().trim();
    return members.where((m) => m.displayName.toLowerCase() == query).firstOrNull ??
        members.where((m) => m.displayName.toLowerCase().startsWith('$query ')).firstOrNull ??
        members.where((m) => m.displayName.toLowerCase().contains(query)).firstOrNull;
  }

  /// Calculates Levenshtein edit distance between two strings.
  static int _levenshtein(String s, String t) {
    if (s == t) return 0;
    if (s.isEmpty) return t.length;
    if (t.isEmpty) return s.length;

    List<int> v0 = List<int>.generate(t.length + 1, (i) => i);
    List<int> v1 = List<int>.filled(t.length + 1, 0);

    for (int i = 0; i < s.length; i++) {
      v1[0] = i + 1;
      for (int j = 0; j < t.length; j++) {
        int cost = (s.codeUnitAt(i) == t.codeUnitAt(j)) ? 0 : 1;
        v1[j + 1] = [v1[j] + 1, v0[j + 1] + 1, v0[j] + cost].reduce((a, b) => a < b ? a : b);
      }
      for (int j = 0; j < t.length + 1; j++) {
        v0[j] = v1[j];
      }
    }
    return v1[t.length];
  }
}
