import '../enums/expense_category.dart';
import '../enums/split_type.dart';
import 'expense_partial_payment.dart';
import 'expense_split.dart';

/// Immutable Expense entity.
/// All monetary math is stored in integer paise.
class Expense {
  final String id;
  final String tripId;
  final String title;
  final int amountInPaise;
  final ExpenseCategory category;
  final String paidById;
  final Map<String, int>? paidByMap;
  final List<ExpenseSplit> splits;
  final SplitType splitType;
  final String? location;
  final double? latitude;
  final double? longitude;
  final String? receiptUrl;
  final String? voiceTranscript;
  final DateTime createdAt;
  final DateTime updatedAt;
  final bool isDeleted;
  final bool isPartialPaymentEnabled;
  final int? _paidAmountInPaise;
  final int? _remainingAmountInPaise;
  final ExpensePaymentStatus? _paymentStatus;
  final List<ExpensePartialPayment> partialPayments;
  final String? remainingCustodianMemberId;

  const Expense({
    required this.id,
    required this.tripId,
    required this.title,
    required this.amountInPaise,
    required this.category,
    required this.paidById,
    this.paidByMap,
    required this.splits,
    this.splitType = SplitType.equal,
    this.location,
    this.latitude,
    this.longitude,
    this.receiptUrl,
    this.voiceTranscript,
    required this.createdAt,
    required this.updatedAt,
    this.isDeleted = false,
    this.isPartialPaymentEnabled = false,
    int? paidAmountInPaise,
    int? remainingAmountInPaise,
    ExpensePaymentStatus? paymentStatus,
    this.partialPayments = const [],
    this.remainingCustodianMemberId,
  // ignore: prefer_initializing_formals
  })  : _paidAmountInPaise = paidAmountInPaise,
        // ignore: prefer_initializing_formals
        _remainingAmountInPaise = remainingAmountInPaise,
        // ignore: prefer_initializing_formals
        _paymentStatus = paymentStatus;

  /// Actual integer paise paid so far (equals [amountInPaise] for standard full expenses).
  int get paidAmountInPaise {
    if (!isPartialPaymentEnabled) return amountInPaise;
    if (_paidAmountInPaise != null) {
      return _paidAmountInPaise.clamp(0, amountInPaise);
    }
    if (partialPayments.isNotEmpty) {
      final sum = partialPayments.fold<int>(0, (acc, p) => acc + p.amountInPaise);
      return sum.clamp(0, amountInPaise);
    }
    return amountInPaise;
  }

  /// Remaining unpaid liability in integer paise (`0` for standard/settled expenses).
  int get remainingAmountInPaise {
    if (!isPartialPaymentEnabled) return 0;
    final explicitRemaining = _remainingAmountInPaise;
    if (_paidAmountInPaise == null && explicitRemaining != null) {
      return explicitRemaining.clamp(0, amountInPaise);
    }
    return (amountInPaise - paidAmountInPaise).clamp(0, amountInPaise);
  }

  ExpensePaymentStatus get paymentStatus =>
      _paymentStatus ??
      ExpensePaymentStatus.derive(
        amountInPaise: amountInPaise,
        paidAmountInPaise: paidAmountInPaise,
        isPartialPaymentEnabled: isPartialPaymentEnabled,
      );

  bool get isPaidFull => remainingAmountInPaise == 0;
  bool get hasPendingBalance => isPartialPaymentEnabled && remainingAmountInPaise > 0;
  String? get locationName => location;

  /// Effective member ID responsible for paying/managing the remaining balance.
  /// Defaults to [paidById] (the advance payer) when unset.
  String get effectiveRemainingCustodianId =>
      (remainingCustodianMemberId != null &&
              remainingCustodianMemberId!.isNotEmpty)
          ? remainingCustodianMemberId!
          : paidById;

  Expense copyWith({
    String? id,
    String? tripId,
    String? title,
    int? amountInPaise,
    ExpenseCategory? category,
    String? paidById,
    Map<String, int>? paidByMap,
    List<ExpenseSplit>? splits,
    SplitType? splitType,
    String? location,
    double? latitude,
    double? longitude,
    String? receiptUrl,
    String? voiceTranscript,
    DateTime? createdAt,
    DateTime? updatedAt,
    bool? isDeleted,
    bool? isPartialPaymentEnabled,
    int? paidAmountInPaise,
    int? remainingAmountInPaise,
    ExpensePaymentStatus? paymentStatus,
    List<ExpensePartialPayment>? partialPayments,
    String? remainingCustodianMemberId,
  }) {
    final nextTotal = amountInPaise ?? this.amountInPaise;
    final nextPartialEnabled =
        isPartialPaymentEnabled ?? this.isPartialPaymentEnabled;
    final nextPaid = nextPartialEnabled
        ? (paidAmountInPaise ?? _paidAmountInPaise ?? this.paidAmountInPaise)
            .clamp(0, nextTotal)
        : nextTotal;
    final nextRemaining = nextPartialEnabled
        ? (remainingAmountInPaise ?? (nextTotal - nextPaid)).clamp(0, nextTotal)
        : 0;
    final nextStatus = paymentStatus ??
        ExpensePaymentStatus.derive(
          amountInPaise: nextTotal,
          paidAmountInPaise: nextPaid,
          isPartialPaymentEnabled: nextPartialEnabled,
        );

    return Expense(
      id: id ?? this.id,
      tripId: tripId ?? this.tripId,
      title: title ?? this.title,
      amountInPaise: nextTotal,
      category: category ?? this.category,
      paidById: paidById ?? this.paidById,
      paidByMap: paidByMap ?? this.paidByMap,
      splits: splits ?? this.splits,
      splitType: splitType ?? this.splitType,
      location: location ?? this.location,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      receiptUrl: receiptUrl ?? this.receiptUrl,
      voiceTranscript: voiceTranscript ?? this.voiceTranscript,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      isDeleted: isDeleted ?? this.isDeleted,
      isPartialPaymentEnabled: nextPartialEnabled,
      paidAmountInPaise: nextPaid,
      remainingAmountInPaise: nextRemaining,
      paymentStatus: nextStatus,
      partialPayments: partialPayments ?? this.partialPayments,
      remainingCustodianMemberId:
          remainingCustodianMemberId ?? this.remainingCustodianMemberId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'tripId': tripId,
        'title': title,
        'amountInPaise': amountInPaise,
        'category': category.name,
        'paidById': paidById,
        if (paidByMap != null && paidByMap!.isNotEmpty) 'paidByMap': paidByMap,
        'splits': splits.map((s) => s.toJson()).toList(),
        'splitType': splitType.name,
        if (location != null && location!.isNotEmpty) 'location': location,
        if (latitude != null) 'latitude': latitude,
        if (longitude != null) 'longitude': longitude,
        'receiptUrl': receiptUrl,
        'voiceTranscript': voiceTranscript,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'isDeleted': isDeleted,
        'isPartialPaymentEnabled': isPartialPaymentEnabled,
        'paidAmountInPaise': paidAmountInPaise,
        'remainingAmountInPaise': remainingAmountInPaise,
        'paymentStatus': paymentStatus.dbValue,
        if (remainingCustodianMemberId != null &&
            remainingCustodianMemberId!.isNotEmpty)
          'remainingCustodianMemberId': remainingCustodianMemberId,
        if (partialPayments.isNotEmpty)
          'partialPayments': partialPayments.map((p) => p.toJson()).toList(),
      };

  factory Expense.fromJson(Map<String, dynamic> json) {
    final parsedTotal = (json['amountInPaise'] as num?)?.toInt() ??
        (json['amount_in_paise'] as num?)?.toInt() ??
        ((json['amount'] as num?)?.toDouble() != null
            ? ((json['amount'] as num).toDouble() * 100).round()
            : 0);

    final rawPartialFlag =
        json['isPartialPaymentEnabled'] ?? json['is_partial_payment_enabled'];
    final parsedPayments = ((json['partialPayments'] ?? json['partial_payments']) as List<dynamic>?)
            ?.map((e) => ExpensePartialPayment.fromJson(
                e is Map<String, dynamic> ? e : Map<String, dynamic>.from(e as Map)))
            .toList() ??
        const <ExpensePartialPayment>[];

    final rawPaid = (json['paidAmountInPaise'] as num?)?.toInt() ??
        (json['paid_amount_in_paise'] as num?)?.toInt();
    final rawStatusStr =
        (json['paymentStatus'] ?? json['payment_status'])?.toString();
    final bool inferredPartialFromStatus = rawStatusStr != null &&
        (rawStatusStr.toLowerCase() == 'partially_paid' ||
            rawStatusStr.toLowerCase() == 'unpaid');
    final bool isPartialEnabled = rawPartialFlag is bool
        ? rawPartialFlag
        : (rawPartialFlag is num
            ? rawPartialFlag != 0
            : (inferredPartialFromStatus ||
                (rawPaid != null && rawPaid < parsedTotal) ||
                parsedPayments.isNotEmpty));

    final int effectivePaid = isPartialEnabled
        ? (rawPaid ??
                (parsedPayments.isNotEmpty
                    ? parsedPayments.fold<int>(0, (s, p) => s + p.amountInPaise)
                    : parsedTotal))
            .clamp(0, parsedTotal)
        : parsedTotal;

    final int effectiveRemaining =
        isPartialEnabled ? (parsedTotal - effectivePaid).clamp(0, parsedTotal) : 0;

    final ExpensePaymentStatus effectiveStatus = rawStatusStr != null && !isPartialEnabled
        ? ExpensePaymentStatus.fromString(rawStatusStr)
        : ExpensePaymentStatus.derive(
            amountInPaise: parsedTotal,
            paidAmountInPaise: effectivePaid,
            isPartialPaymentEnabled: isPartialEnabled,
          );

    return Expense(
      id: (json['id'] ?? '').toString(),
      tripId: (json['tripId'] ?? json['trip_id'] ?? '').toString(),
      title: (json['title'] ?? 'Expense').toString(),
      amountInPaise: parsedTotal,
      category: ExpenseCategory.fromString((json['category'] ?? 'general').toString()),
      paidById: (json['paidById'] ??
                  json['paid_by_id'] ??
                  json['paid_by_member_id'] ??
                  json['paidByMemberId'] ??
                  json['paidByUserId'] ??
                  json['paid_by_user_id'])
              ?.toString() ??
          (json['paidByMap'] is Map && (json['paidByMap'] as Map).isNotEmpty
              ? (json['paidByMap'] as Map).keys.first.toString()
              : (json['paid_by_map'] is Map && (json['paid_by_map'] as Map).isNotEmpty
                  ? (json['paid_by_map'] as Map).keys.first.toString()
                  : '')),
      paidByMap: json['paidByMap'] != null && json['paidByMap'] is Map
          ? (json['paidByMap'] as Map).map((k, v) => MapEntry(k.toString(), (v as num).toInt()))
          : (json['paid_by_map'] != null && json['paid_by_map'] is Map
              ? (json['paid_by_map'] as Map).map((k, v) => MapEntry(k.toString(), (v as num).toInt()))
              : null),
      splits: (json['splits'] as List<dynamic>?)
              ?.map((e) => ExpenseSplit.fromJson(
                  e is Map<String, dynamic> ? e : Map<String, dynamic>.from(e as Map)))
              .toList() ??
          [],
      splitType: SplitType.fromString(
          (json['splitType'] ?? json['split_type'] ?? 'equal').toString()),
      location: (json['location'] ?? json['locationName'] ?? json['location_name']) as String?,
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      receiptUrl: (json['receiptUrl'] ?? json['receipt_url']) as String?,
      voiceTranscript: (json['voiceTranscript'] ?? json['voice_transcript']) as String?,
      createdAt: json['createdAt'] != null
          ? DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now()
          : (json['created_at'] != null
              ? DateTime.tryParse(json['created_at'] as String) ?? DateTime.now()
              : DateTime.now()),
      updatedAt: json['updatedAt'] != null
          ? DateTime.tryParse(json['updatedAt'] as String) ?? DateTime.now()
          : (json['updated_at'] != null
              ? DateTime.tryParse(json['updated_at'] as String) ?? DateTime.now()
              : DateTime.now()),
      isDeleted: (json['isDeleted'] ?? json['is_deleted']) as bool? ?? false,
      isPartialPaymentEnabled: isPartialEnabled,
      paidAmountInPaise: effectivePaid,
      remainingAmountInPaise: effectiveRemaining,
      paymentStatus: effectiveStatus,
      partialPayments: parsedPayments,
      remainingCustodianMemberId: (json['remainingCustodianMemberId'] ??
              json['remaining_custodian_member_id'])
          ?.toString(),
    );
  }
}
