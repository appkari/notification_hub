import 'package:notihub/services/notification_service.dart'
    show NotificationService, PendingDrain;

/// A [NotificationService] that records its calls in [log] and answers from
/// fields. Anything the tests do not use throws.
class RecordingService implements NotificationService {
  RecordingService(this.log);

  final List<String> log;
  bool granted = true;
  bool listening = false;
  bool permissionResult = true;
  Object? initializeError;
  Object? drainError;
  final drains = <PendingDrain>[];
  final forceArgs = <bool>[];
  void Function()? onDrain;
  Future<void> Function()? drainGate;

  @override
  bool get isListening => listening;

  @override
  Future<void> initialize() async {
    log.add('service.initialize');
    if (initializeError != null) throw initializeError!;
  }

  @override
  Future<bool> isPermissionGranted() async {
    log.add('service.isPermissionGranted');
    return granted;
  }

  @override
  Future<bool> requestPermission() async {
    log.add('service.requestPermission');
    return permissionResult;
  }

  @override
  Future<void> openNotificationSettings() async {
    log.add('service.openNotificationSettings');
  }

  @override
  Future<void> startListening() async {
    log.add('service.startListening');
    listening = true;
  }

  @override
  Future<void> stopListening() async {
    log.add('service.stopListening');
    listening = false;
  }

  @override
  Future<PendingDrain> drainPendingEvents({
    DateTime? now,
    bool force = false,
  }) async {
    log.add('service.drain force=$force');
    forceArgs.add(force);
    onDrain?.call();
    await drainGate?.call();
    if (drainError != null) throw drainError!;
    return drains.isEmpty ? const PendingDrain() : drains.removeAt(0);
  }

  @override
  Future<void> ackPendingEvents(int upToSeq, {bool redeliver = false}) async {
    log.add(
      redeliver ? 'service.ack $upToSeq redeliver' : 'service.ack $upToSeq',
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}
