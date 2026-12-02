import 'package:flutter/material.dart';
import '../../core/utils/error_formatter.dart';
import '../../data/repositories/trip_repository.dart';
import '../../domain/models/guest_user.dart';
import '../../domain/models/trip.dart';

class CreateTripViewModel extends ChangeNotifier {
  final TripRepository tripRepo;

  String _name = '';
  String? _description;
  String _emoji = '✈️';
  bool _userPickedEmoji = false;
  int _coverGradientIndex = 0;
  String _currencyCode = 'INR';
  String _tripMode = 'split_only'; // 'split_only' or 'split_and_journey'
  DateTime? _startDate;
  DateTime? _endDate;
  final List<String> _friendNames = [];
  bool _isCreating = false;
  String? _errorMessage;

  CreateTripViewModel({required this.tripRepo});

  String get name => _name;
  String? get description => _description;
  String get emoji => _emoji;
  int get coverGradientIndex => _coverGradientIndex;
  String get currencyCode => _currencyCode;
  String get tripMode => _tripMode;
  DateTime? get startDate => _startDate;
  DateTime? get endDate => _endDate;
  List<String> get friendNames => List.unmodifiable(_friendNames);
  bool get isCreating => _isCreating;
  String? get errorMessage => _errorMessage;

  bool get isValid => _name.trim().isNotEmpty;

  /// Suggests a destination emoji based on the trip title keywords.
  static String suggestEmojiForName(String rawName) {
    final lower = rawName.trim().toLowerCase();
    if (lower.isEmpty) return '✈️';
    if (_containsAny(lower, const ['goa', 'beach', 'sea', 'island', 'bali', 'phuket', 'coast', 'andaman'])) {
      return '🏖️';
    }
    if (_containsAny(lower, const ['manali', 'trek', 'mountain', 'hill', 'ladakh', 'spiti', 'shimla', 'kasol', 'leh', 'ski'])) {
      return '🏔️';
    }
    if (_containsAny(lower, const ['jaipur', 'city', 'delhi', 'mumbai', 'udaipur', 'palace', 'rome', 'paris', 'london', 'weekend'])) {
      return '🏛️';
    }
    if (_containsAny(lower, const ['coorg', 'camp', 'forest', 'jungle', 'wayanad', 'munnar', 'getaway'])) {
      return '🏕️';
    }
    if (_containsAny(lower, const ['road', 'drive', 'bike', 'car'])) {
      return '🚗';
    }
    if (_containsAny(lower, const ['birthday', 'party', 'dinner', 'food'])) {
      return '🎉';
    }
    return '✈️';
  }

  static bool _containsAny(String haystack, List<String> needles) {
    for (final needle in needles) {
      if (haystack.contains(needle)) return true;
    }
    return false;
  }

  void setName(String val) {
    _name = val;
    if (!_userPickedEmoji) {
      _emoji = suggestEmojiForName(val);
    }
    notifyListeners();
  }

  void setDescription(String? val) {
    _description = val;
    notifyListeners();
  }

  void setEmoji(String val, {bool userPicked = true}) {
    _emoji = val;
    _userPickedEmoji = userPicked;
    notifyListeners();
  }

  void setCoverGradientIndex(int val) {
    _coverGradientIndex = val;
    notifyListeners();
  }

  void setCurrencyCode(String val) {
    _currencyCode = val;
    notifyListeners();
  }

  void setTripMode(String mode) {
    _tripMode = mode;
    notifyListeners();
  }

  void setDateRange(DateTime? start, DateTime? end) {
    _startDate = start;
    _endDate = end;
    notifyListeners();
  }

  void clearDateRange() {
    _startDate = null;
    _endDate = null;
    notifyListeners();
  }

  void addFriendName(String name) {
    final trimmed = name.trim();
    if (trimmed.isNotEmpty && !_friendNames.contains(trimmed)) {
      _friendNames.add(trimmed);
      notifyListeners();
    }
  }

  void removeFriendName(String name) {
    _friendNames.remove(name);
    notifyListeners();
  }

  void resetForm() {
    _name = '';
    _description = null;
    _emoji = '✈️';
    _userPickedEmoji = false;
    _coverGradientIndex = 0;
    _currencyCode = 'INR';
    _tripMode = 'split_only';
    _startDate = null;
    _endDate = null;
    _friendNames.clear();
    _isCreating = false;
    _errorMessage = null;
    notifyListeners();
  }

  void reset() => resetForm();

  Future<Trip?> createTrip(GuestUser creator) async {
    if (!isValid || _isCreating) return null;
    _isCreating = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final trip = await tripRepo.createTrip(
        name: _name,
        description: _description,
        emoji: _emoji,
        coverGradientIndex: _coverGradientIndex,
        currencyCode: _currencyCode,
        creator: creator,
        initialFriendNames: _friendNames,
        tripMode: _tripMode,
        startedAt: _startDate,
        endDate: _endDate,
      );
      resetForm();
      return trip;
    } catch (e) {
      _errorMessage = KithErrorFormatter.format(e);
      return null;
    } finally {
      _isCreating = false;
      if (!_isDisposed && hasListeners) notifyListeners();
    }
  }

  bool _isDisposed = false;

  @override
  void notifyListeners() {
    if (!_isDisposed && hasListeners) {
      super.notifyListeners();
    }
  }

  @override
  void dispose() {
    _isDisposed = true;
    super.dispose();
  }
}
