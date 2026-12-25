import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

// Top-level background message entry point (MANDATORY for background & terminated state)
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  debugPrint("FCM Background Message Received ID: ${message.messageId}");
  NotificationService.showNotificationFromRemoteMessage(message);
}

class NotificationService {
  static final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  static final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'high_importance_channel', // id
    'High Importance Notifications', // name
    description: 'This channel is used for important ride alerts & notifications.',
    importance: Importance.max,
    playSound: true,
    enableVibration: true,
  );

  /// Initialize FCM, local notifications plugin, and background handlers
  static Future<void> initialize() async {
    // 1. Set background messaging handler
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    // 2. Request Notification Permissions (Android 13+ & iOS)
    NotificationSettings settings = await _messaging.requestPermission(
      alert: true,
      announcement: false,
      badge: true,
      carPlay: false,
      criticalAlert: true,
      provisional: false,
      sound: true,
    );

    debugPrint("User notification permission status: ${settings.authorizationStatus}");

    // 3. Initialize Flutter Local Notifications for foreground & background alerts
    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');

    const DarwinInitializationSettings initializationSettingsDarwin =
        DarwinInitializationSettings(
      requestAlertPermission: true,
      requestBadgePermission: true,
      requestSoundPermission: true,
    );

    const InitializationSettings initializationSettings = InitializationSettings(
      android: initializationSettingsAndroid,
      iOS: initializationSettingsDarwin,
    );

    await _localNotifications.initialize(
      settings: initializationSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) {
        debugPrint("Local Notification Clicked with payload: ${response.payload}");
      },
    );

    // Create Notification Channel for Android
    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(_channel);

    // Enable foreground notification presentation options
    await FirebaseMessaging.instance.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );

    // 4. Foreground Message Listener
    FirebaseMessaging.onMessage.listen((RemoteMessage message) {
      debugPrint("FCM Foreground Message Received: ${message.notification?.title}");
      showNotificationFromRemoteMessage(message);
    });

    // 5. Handle app opened from background state via notification tap
    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) {
      debugPrint("FCM Notification Opened App from Background: ${message.data}");
    });

    // 6. Handle app launched from terminated state via notification tap
    RemoteMessage? initialMessage = await _messaging.getInitialMessage();
    if (initialMessage != null) {
      debugPrint("FCM Notification Opened App from Terminated State: ${initialMessage.data}");
    }
  }

  /// Displays a heads-up notification banner locally on the device
  static Future<void> showNotificationFromRemoteMessage(RemoteMessage message) async {
    RemoteNotification? notification = message.notification;
    AndroidNotification? android = message.notification?.android;

    String? title = notification?.title ?? message.data['title'] ?? 'Ride Alert';
    String? body = notification?.body ?? message.data['body'] ?? 'You have a new update.';

    if (title != null && body != null) {
      _localNotifications.show(
        id: notification.hashCode,
        title: title,
        body: body,
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            icon: android?.smallIcon ?? '@mipmap/ic_launcher',
            importance: Importance.max,
            priority: Priority.high,
            playSound: true,
            enableVibration: true,
          ),
          iOS: const DarwinNotificationDetails(
            presentAlert: true,
            presentBadge: true,
            presentSound: true,
          ),
        ),
        payload: jsonEncode(message.data),
      );
    }
  }

  /// Save or update FCM Token in Firestore for current logged in user/driver
  static Future<void> saveTokenToDatabase(String userId) async {
    try {
      String? token = await _messaging.getToken();
      if (token != null && token.isNotEmpty) {
        debugPrint("Saving FCM Token for User [$userId]: $token");

        // Update in users collection
        final userDoc = FirebaseFirestore.instance.collection('users').doc(userId);
        final userSnap = await userDoc.get();
        if (userSnap.exists) {
          await userDoc.update({'fcmToken': token});
        }

        // Update in drivers collection if exists
        final driverDoc = FirebaseFirestore.instance.collection('drivers').doc(userId);
        final driverSnap = await driverDoc.get();
        if (driverSnap.exists) {
          await driverDoc.update({'fcmToken': token});
        }
      }

      // Listen to FCM Token refreshes
      _messaging.onTokenRefresh.listen((newToken) async {
        debugPrint("FCM Token Refreshed for User [$userId]: $newToken");
        final uDoc = FirebaseFirestore.instance.collection('users').doc(userId);
        if ((await uDoc.get()).exists) {
          await uDoc.update({'fcmToken': newToken});
        }
        final dDoc = FirebaseFirestore.instance.collection('drivers').doc(userId);
        if ((await dDoc.get()).exists) {
          await dDoc.update({'fcmToken': newToken});
        }
      });
    } catch (e) {
      debugPrint("Error saving FCM Token: $e");
    }
  }

  /// Helper to send Push Notification to specific target FCM Token
  static Future<void> sendNotification({
    required String targetToken,
    required String title,
    required String body,
    Map<String, String>? data,
  }) async {
    if (targetToken.isEmpty) return;

    try {
      // Direct FCM send / local triggers log
      debugPrint("Sending Push Notification to Token: $targetToken");
      debugPrint("Title: $title | Body: $body");
      // Note: In client apps, Firestore triggers or Cloud Functions handle sending,
      // or HTTP REST call can be performed if Server Key is configured.
    } catch (e) {
      debugPrint("Error sending push notification: $e");
    }
  }
}
