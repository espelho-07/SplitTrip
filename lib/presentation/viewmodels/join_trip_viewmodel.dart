import 'package:flutter/material.dart';
import '../../core/network/api_exceptions.dart';
import '../../core/utils/error_formatter.dart';
import '../../data/repositories/trip_repository.dart';
import '../../domain/models/guest_user.dart';
import '../../domain/models/trip.dart';
import '../../domain/models/trip_preview.dart';

class JoinTripViewModel extends ChangeNotifier {
  final TripRepository tripRepo;

  String _code = '';
  TripPreview? _preview;
  bool _isLoadingPreview = false;
  bool _isJoining = false;
  bool _requiresReauth = false;
  String? _errorMessage;

  JoinTripViewModel({required this.tripRepo});

  String get code => _code;
  TripPreview? get preview => _preview;
  bool get isLoadingPreview => _isLoadingPreview;
  bool get isJoining => _isJoining;
  bool get requiresReauth => _requiresReauth;
  String? get errorMessage => _errorMessage;

  void setCode(String val) {
    _code = val.toUpperCase().trim();
    _errorMessage = null;
    _preview = null;
    notifyListeners();
  }

  void clearPreview() {
    _preview = null;
    notifyListeners();
  }

  Future<TripPreview?> fetchPreview([String? directCode]) async {
    final targetCode = (directCode ?? _code).trim().toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');
    if (targetCode.length < 4) {
      _errorMessage = 'Please enter a valid 6-character trip code';
      notifyListeners();
      return null;
    }

    _isLoadingPreview = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final p = await tripRepo.getTripPreview(targetCode);
      if (p == null) {
        _errorMessage = 'This trip does not exist. Check the code and try again.';
      }
      _preview = p;
      return p;
    } on ApiException catch (e) {
      if (e.statusCode == 410 || e.code == 'TRIP_ALREADY_COMPLETED') {
        _errorMessage = 'This trip has already been completed';
      } else {
        _errorMessage = KithErrorFormatter.format(e, context: 'join');
      }
      return null;
    } catch (e) {
      _errorMessage = KithErrorFormatter.format(e, context: 'join');
      return null;
    } finally {
      _isLoadingPreview = false;
      notifyListeners();
    }
  }

  Future<Trip?> joinTrip(
    GuestUser user, [
    String? directCode,
    String? claimMemberId,
    String? claimToken,
    bool joinAsNewMember = false,
  ]) async {
    if (_isJoining) return null;

    final targetCode = (directCode ?? _code).trim().toUpperCase().replaceAll(RegExp(r'[\s\-]'), '');
    if (targetCode.isEmpty) {
      _errorMessage = 'Please enter a 6-character trip code';
      notifyListeners();
      return null;
    }

    _isJoining = true;
    _requiresReauth = false;
    _errorMessage = null;
    notifyListeners();

    try {
      final trip = await tripRepo.joinTrip(
        inviteCodeOrId: targetCode,
        user: user,
        claimMemberId: claimMemberId,
        claimToken: claimToken,
        joinAsNewMember: joinAsNewMember || (claimMemberId == null || claimMemberId.isEmpty),
      );

      return trip;
    } catch (e) {
      _requiresReauth =
          e is UnauthorizedException ||
          (e is ApiException && e.statusCode == 401) ||
          e.toString().toLowerCase().contains('session expired');
      _errorMessage = KithErrorFormatter.format(e, context: 'join');
      return null;
    } finally {
      _isJoining = false;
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
