import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

class NotificationService {
  NotificationService._();
  static final NotificationService instance = NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  static const String _kTerminalChannelId = 'nodepailot_terminal_channel';
  static const String _kTerminalChannelName = 'Terminal Sessions';
  static const String _kTerminalChannelDesc = 'Ongoing active SSH terminal sessions';

  static const String _kTransferChannelId = 'nodepailot_transfer_channel';
  static const String _kTransferChannelName = 'File Transfers';
  static const String _kTransferChannelDesc = 'Background SFTP download and upload progress';

  Future<void> init() async {
    if (_initialized) return;

    // Notifications are Android/iOS/desktop-only — no web implementation.
    if (kIsWeb) return;

    const androidSettings = AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(android: androidSettings);

    try {
      await _plugin.initialize(
        initSettings,
        onDidReceiveNotificationResponse: (response) {
          debugPrint('Notification clicked: ${response.payload}');
        },
      );

      // Request notification permissions for Android 13+ (API 33+)
      if (defaultTargetPlatform == TargetPlatform.android) {
        final androidImpl = _plugin.resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
        await androidImpl?.requestNotificationsPermission();
      }

      _initialized = true;
    } catch (e) {
      debugPrint('NotificationService init error: $e');
    }
  }

  /// Shows an ongoing foreground notification while a terminal session is active.
  /// Prevents the OS from killing the background SSH socket and keeps the user informed.
  Future<void> showTerminalActiveNotification({
    required int id,
    required String serverName,
    required String host,
    required int port,
    String? status,
  }) async {
    if (!_initialized) await init();

    final androidDetails = AndroidNotificationDetails(
      _kTerminalChannelId,
      _kTerminalChannelName,
      channelDescription: _kTerminalChannelDesc,
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
      showWhen: true,
      usesChronometer: false,
      subText: 'tmux persistent session',
      category: AndroidNotificationCategory.service,
      icon: '@mipmap/ic_launcher',
    );

    final details = NotificationDetails(android: androidDetails);

    try {
      await _plugin.show(
        id,
        '🟢 Terminal Active • $serverName',
        status ?? 'Connected to $host:$port (Session protected in background)',
        details,
        payload: 'terminal_$id',
      );
    } catch (e) {
      debugPrint('Error showing terminal notification: $e');
    }
  }

  /// Updates status on the active notification (e.g. running command, output summary)
  Future<void> updateTerminalNotification({
    required int id,
    required String serverName,
    required String message,
  }) async {
    if (!_initialized) await init();

    final androidDetails = AndroidNotificationDetails(
      _kTerminalChannelId,
      _kTerminalChannelName,
      channelDescription: _kTerminalChannelDesc,
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
      showWhen: true,
      subText: 'tmux active',
      category: AndroidNotificationCategory.service,
      icon: '@mipmap/ic_launcher',
    );

    final details = NotificationDetails(android: androidDetails);

    try {
      await _plugin.show(
        id,
        '🟢 Terminal • $serverName',
        message,
        details,
        payload: 'terminal_$id',
      );
    } catch (e) {
      debugPrint('Error updating terminal notification: $e');
    }
  }

  /// Shows an ongoing foreground notification while a file transfer (download/upload) is running in the background.
  Future<void> showTransferNotification({
    required int id,
    required String title,
    required String message,
    int? progress,
    int? maxProgress,
  }) async {
    if (!_initialized) await init();

    final showProgress = progress != null && maxProgress != null && maxProgress > 0;

    final androidDetails = AndroidNotificationDetails(
      _kTransferChannelId,
      _kTransferChannelName,
      channelDescription: _kTransferChannelDesc,
      importance: Importance.low,
      priority: Priority.low,
      ongoing: true,
      autoCancel: false,
      showWhen: true,
      showProgress: showProgress,
      maxProgress: maxProgress ?? 0,
      progress: progress ?? 0,
      indeterminate: !showProgress,
      category: AndroidNotificationCategory.progress,
      icon: '@mipmap/ic_launcher',
    );

    final details = NotificationDetails(android: androidDetails);

    try {
      await _plugin.show(
        id,
        title,
        message,
        details,
        payload: 'transfer_$id',
      );
    } catch (e) {
      debugPrint('Error showing transfer notification: $e');
    }
  }

  /// Shows a completed transfer notification that user can dismiss.
  Future<void> showTransferCompleteNotification({
    required int id,
    required String title,
    required String message,
  }) async {
    if (!_initialized) await init();

    final androidDetails = const AndroidNotificationDetails(
      _kTransferChannelId,
      _kTransferChannelName,
      channelDescription: _kTransferChannelDesc,
      importance: Importance.defaultImportance,
      priority: Priority.defaultPriority,
      ongoing: false,
      autoCancel: true,
      showWhen: true,
      category: AndroidNotificationCategory.status,
      icon: '@mipmap/ic_launcher',
    );

    final details = NotificationDetails(android: androidDetails);

    try {
      await _plugin.show(
        id,
        title,
        message,
        details,
        payload: 'transfer_done_$id',
      );
    } catch (e) {
      debugPrint('Error showing transfer complete notification: $e');
    }
  }

  /// Cancels any specific notification by ID
  Future<void> cancelNotification(int id) async {
    try {
      await _plugin.cancel(id);
    } catch (e) {
      debugPrint('Error cancelling notification $id: $e');
    }
  }

  /// Cancels the ongoing notification when terminal disconnects
  Future<void> cancelTerminalNotification(int id) async {
    try {
      await _plugin.cancel(id);
    } catch (e) {
      debugPrint('Error cancelling notification: $e');
    }
  }

  Future<void> cancelAll() async {
    try {
      await _plugin.cancelAll();
    } catch (e) {
      debugPrint('Error cancelling all notifications: $e');
    }
  }
}
