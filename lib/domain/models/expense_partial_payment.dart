/// Canonical persisted payment status for an expense.
enum ExpensePaymentStatus {
  paidFull('paid_full'),
  partiallyPaid('partially_paid'),
  unpaid('unpaid');

  final String dbValue;
  const ExpensePaymentStatus(this.dbValue);

  static ExpensePaymentStatus fromString(String? value) {
    switch (value?.trim().toLowerCase()) {
      case 'partially_paid':
      case 'partiallypaid':
      case 'partial':
        return ExpensePaymentStatus.partiallyPaid;
      case 'unpaid':
        return ExpensePaymentStatus.unpaid;
      case 'paid_full':
      case 'paidfull':
      case 'paid':
      default:
        return ExpensePaymentStatus.paidFull;
    }
  }

  /// Deterministically derives status using strict integer paise bounds.
  static ExpensePaymentStatus derive({
    required int amountInPaise,
    required int paidAmountInPaise,
    required bool isPartialPaymentEnabled,
  }) {
    if (!isPartialPaymentEnabled) {
      return ExpensePaymentStatus.paidFull;
    }
    if (paidAmountInPaise <= 0) {
      return ExpensePaymentStatus.unpaid;
    }
    if (paidAmountInPaise >= amountInPaise) {
      return ExpensePaymentStatus.paidFull;
    }
    return ExpensePaymentStatus.partiallyPaid;
  }

  String get displayLabel {
    switch (this) {
      case ExpensePaymentStatus.paidFull:
        return 'Paid in Full';
      case ExpensePaymentStatus.partiallyPaid:
        return 'Partially Paid';
      case ExpensePaymentStatus.unpaid:
        return 'Unpaid';
    }
  }
}

/// Immutable ledger entry capturing an advance or subsequent installment
/// paid toward a specific partial/advance expense. All amounts are integer paise.
class ExpensePartialPayment {
  final String id;
  final String expenseId;
  final String tripId;
  final String paidByMemberId;
  final int amountInPaise;
  final String? note;
  final String paymentMethod;
  final String? clientMutationId;
  final DateTime paidAt;
  final DateTime createdAt;

  const ExpensePartialPayment({
    required this.id,
    required this.expenseId,
    required this.tripId,
    required this.paidByMemberId,
    required this.amountInPaise,
    this.note,
    this.paymentMethod = 'direct',
    this.clientMutationId,
    required this.paidAt,
    required this.createdAt,
  });

  ExpensePartialPayment copyWith({
    String? id,
    String? expenseId,
    String? tripId,
    String? paidByMemberId,
    int? amountInPaise,
    String? note,
    String? paymentMethod,
    String? clientMutationId,
    DateTime? paidAt,
    DateTime? createdAt,
  }) {
    return ExpensePartialPayment(
      id: id ?? this.id,
      expenseId: expenseId ?? this.expenseId,
      tripId: tripId ?? this.tripId,
      paidByMemberId: paidByMemberId ?? this.paidByMemberId,
      amountInPaise: amountInPaise ?? this.amountInPaise,
      note: note ?? this.note,
      paymentMethod: paymentMethod ?? this.paymentMethod,
      clientMutationId: clientMutationId ?? this.clientMutationId,
      paidAt: paidAt ?? this.paidAt,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'expenseId': expenseId,
        'tripId': tripId,
        'paidByMemberId': paidByMemberId,
        'amountInPaise': amountInPaise,
        if (note != null && note!.isNotEmpty) 'note': note,
        'paymentMethod': paymentMethod,
        if (clientMutationId != null && clientMutationId!.isNotEmpty)
          'clientMutationId': clientMutationId,
        'paidAt': paidAt.toIso8601String(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory ExpensePartialPayment.fromJson(Map<String, dynamic> json) {
    final now = DateTime.now();
    final parsedPaidAt = json['paidAt'] != null
        ? DateTime.tryParse(json['paidAt'].toString()) ?? now
        : (json['paid_at'] != null
            ? DateTime.tryParse(json['paid_at'].toString()) ?? now
            : now);
    final parsedCreatedAt = json['createdAt'] != null
        ? DateTime.tryParse(json['createdAt'].toString()) ?? parsedPaidAt
        : (json['created_at'] != null
            ? DateTime.tryParse(json['created_at'].toString()) ?? parsedPaidAt
            : parsedPaidAt);

    return ExpensePartialPayment(
      id: (json['id'] ?? '').toString(),
      expenseId: (json['expenseId'] ?? json['expense_id'] ?? '').toString(),
      tripId: (json['tripId'] ?? json['trip_id'] ?? '').toString(),
      paidByMemberId: (json['paidByMemberId'] ??
              json['paid_by_member_id'] ??
              json['paidById'] ??
              json['paid_by_id'] ??
              '')
          .toString(),
      amountInPaise: (json['amountInPaise'] as num?)?.toInt() ??
          (json['amount_in_paise'] as num?)?.toInt() ??
          0,
      note: json['note']?.toString(),
      paymentMethod: (json['paymentMethod'] ?? json['payment_method'] ?? 'direct').toString(),
      clientMutationId: (json['clientMutationId'] ?? json['client_mutation_id'])?.toString(),
      paidAt: parsedPaidAt,
      createdAt: parsedCreatedAt,
    );
  }
}
