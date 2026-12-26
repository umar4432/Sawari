import 'dart:convert';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_database/firebase_database.dart' as rtdb;
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;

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

  static String? _currentListeningUserId;
  static String _currentRole = 'Passenger';

  /// Update active user role for notification filtering ('Passenger' or 'Driver')
  static void setCurrentRole(String role) {
    if (role.isNotEmpty) {
      _currentRole = role;
      debugPrint("NotificationService: Active role updated to: $_currentRole");
    }
  }

  /// Get active user role
  static String getCurrentRole() => _currentRole;

  /// Role-based & target recipient notification filter
  static bool isNotificationAllowedForRole(Map<String, dynamic> data) {
    final currentUid = FirebaseAuth.instance.currentUser?.uid;
    final targetUserId = (data['targetUserId'] ??
            data['recipientId'] ??
            data['passengerId'] ??
            data['driverId'])
        ?.toString();

    // 1. Target User Check: If a target user ID is specified, ensure it matches current logged in user
    if (targetUserId != null && targetUserId.isNotEmpty && currentUid != null) {
      if (targetUserId != currentUid) {
        debugPrint(
            "Notification ignored: Target user ($targetUserId) != Current user ($currentUid)");
        return false;
      }
    }

    // 2. Role-based Access Control
    final type = data['type']?.toString();
    final role = _currentRole.toLowerCase();

    if (type != null) {
      // Driver-only notifications
      if (type == 'new_ride_request' || type == 'ride_accepted') {
        if (role != 'driver') {
          debugPrint("Notification type '$type' blocked for role '$_currentRole'");
          return false;
        }
      }

      // Passenger-only notifications
      if (type == 'fare_bid' || type == 'driver_arrived' || type == 'ride_completed') {
        if (role != 'passenger') {
          debugPrint("Notification type '$type' blocked for role '$_currentRole'");
          return false;
        }
      }
    }

    return true;
  }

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
      initializationSettings,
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
      final data = Map<String, dynamic>.from(message.data);
      if (isNotificationAllowedForRole(data)) {
        showNotificationFromRemoteMessage(message);
      } else {
        debugPrint("Foreground notification filtered out for current user/role");
      }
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

  /// Listen to real-time notification queue in Realtime Database for the logged-in user
  static void listenToUserNotifications(String userId) {
    if (userId.isEmpty || _currentListeningUserId == userId) return;
    _currentListeningUserId = userId;

    try {
      final ref = rtdb.FirebaseDatabase.instance.ref('userNotifications/$userId');
      ref.limitToLast(1).onChildAdded.listen((event) {
        if (!event.snapshot.exists) return;
        final data = Map<String, dynamic>.from(event.snapshot.value as Map);
        final timestamp = (data['timestamp'] ?? 0) as int;
        // Only process notifications created in the last 30 seconds
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - timestamp < 30000) {
          final title = data['title']?.toString() ?? 'Ride Update';
          final body = data['body']?.toString() ?? '';
          final payload = data['payload'] != null
              ? Map<String, dynamic>.from(data['payload'] as Map)
              : <String, dynamic>{};

          payload['targetUserId'] ??= userId;

          if (isNotificationAllowedForRole(payload)) {
            final stringData = Map<String, String>.from(
              payload.map((k, v) => MapEntry(k.toString(), v.toString())),
            );
            showBannerNotification(
              title: title,
              body: body,
              data: stringData,
            );
          } else {
            debugPrint("Realtime notification skipped due to role/target mismatch");
          }
        }
      });
    } catch (e) {
      debugPrint("Error listening to user notifications: $e");
    }
  }

  /// Displays a heads-up notification banner locally on the device
  static Future<void> showNotificationFromRemoteMessage(RemoteMessage message) async {
    final data = Map<String, dynamic>.from(message.data);
    if (!isNotificationAllowedForRole(data)) {
      debugPrint("Remote message ignored due to role or target mismatch");
      return;
    }

    RemoteNotification? notification = message.notification;
    AndroidNotification? android = message.notification?.android;

    String? title = notification?.title ?? message.data['title'] ?? 'Ride Alert';
    String? body = notification?.body ?? message.data['body'] ?? 'You have a new update.';

    if (title != null && body != null) {
      _localNotifications.show(
        notification.hashCode,
        title,
        body,
        NotificationDetails(
          android: AndroidNotificationDetails(
            _channel.id,
            _channel.name,
            channelDescription: _channel.description,
            icon: android?.smallIcon ?? '@mipmap/ic_launcher',
            largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
            color: const Color(0xFFB7FF18),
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

  /// Trigger local notification banner
  static Future<void> showBannerNotification({
    required String title,
    required String body,
    Map<String, String>? data,
  }) async {
    int notificationId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    await _localNotifications.show(
      notificationId,
      title,
      body,
      NotificationDetails(
        android: AndroidNotificationDetails(
          _channel.id,
          _channel.name,
          channelDescription: _channel.description,
          icon: '@mipmap/ic_launcher',
          largeIcon: const DrawableResourceAndroidBitmap('@mipmap/ic_launcher'),
          color: const Color(0xFFB7FF18),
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
      payload: jsonEncode(data ?? {'type': 'real'}),
    );
  }

  /// REAL CROSS-DEVICE NOTIFICATION DISPATCHER FOR LIVE RIDE & CHAT EVENTS
  static Future<void> notifyUser({
    required String targetUserId,
    required String title,
    required String body,
    Map<String, String>? data,
  }) async {
    if (targetUserId.isEmpty) return;

    try {
      final payloadData = Map<String, String>.from(data ?? {});
      payloadData['targetUserId'] = targetUserId;

      String? fcmToken;

      // 1. Check Firestore users & drivers collections
      final userSnap = await FirebaseFirestore.instance.collection('users').doc(targetUserId).get();
      if (userSnap.exists && userSnap.data()?['fcmToken'] != null) {
        fcmToken = userSnap.data()?['fcmToken'].toString();
      }

      if (fcmToken == null || fcmToken.isEmpty) {
        final driverSnap = await FirebaseFirestore.instance.collection('drivers').doc(targetUserId).get();
        if (driverSnap.exists && driverSnap.data()?['fcmToken'] != null) {
          fcmToken = driverSnap.data()?['fcmToken'].toString();
        }
      }

      // 2. Check Realtime Database for FCM Token fallback
      if (fcmToken == null || fcmToken.isEmpty) {
        try {
          final rtdbTokenSnap = await rtdb.FirebaseDatabase.instance
              .ref('users/$targetUserId/fcmToken')
              .get();
          if (rtdbTokenSnap.exists && rtdbTokenSnap.value != null) {
            fcmToken = rtdbTokenSnap.value.toString();
          }
        } catch (_) {}
      }

      debugPrint("Dispatching Real Push Notification to Target User [$targetUserId] Token [$fcmToken]: $title");

      // 3. Write to Realtime Database userNotifications queue for target user's immediate cross-device sync
      try {
        final notifRef = rtdb.FirebaseDatabase.instance.ref('userNotifications/$targetUserId').push();
        await notifRef.set({
          'id': notifRef.key,
          'title': title,
          'body': body,
          'payload': payloadData,
          'timestamp': rtdb.ServerValue.timestamp,
        });
      } catch (e) {
        debugPrint("Error pushing to RTDB userNotifications queue: $e");
      }

      // 4. Send FCM Push Notification if recipient token exists
      if (fcmToken != null && fcmToken.isNotEmpty) {
        await sendNotification(
          targetToken: fcmToken,
          title: title,
          body: body,
          data: payloadData,
        );
      }

      // 5. DO NOT trigger local banner on sender's device!
      // Only display local banner if targetUserId IS the logged-in user on this device AND role permits
      final currentUid = FirebaseAuth.instance.currentUser?.uid;
      if (currentUid != null && targetUserId == currentUid && isNotificationAllowedForRole(payloadData)) {
        await showBannerNotification(
          title: title,
          body: body,
          data: payloadData,
        );
      }
    } catch (e) {
      debugPrint("Error sending push notification to user $targetUserId: $e");
    }
  }

  // Real Event: Driver bids on Passenger's ride
  static Future<void> notifyPassengerNewBid({
    required String passengerId,
    required String driverName,
    required String fare,
    required String rideId,
  }) async {
    await notifyUser(
      targetUserId: passengerId,
      title: '💰 New Fare Offer Received!',
      body: 'Driver $driverName offered PKR $fare for your ride request.',
      data: {
        'type': 'fare_bid',
        'driverName': driverName,
        'fare': fare,
        'rideId': rideId,
      },
    );
  }

  // Real Event: Passenger accepts Driver's bid
  static Future<void> notifyDriverRideAccepted({
    required String driverId,
    required String passengerName,
    required String fare,
    required String rideId,
  }) async {
    await notifyUser(
      targetUserId: driverId,
      title: '✅ Ride Offer Accepted!',
      body: 'Passenger $passengerName accepted your bid of PKR $fare. Tap to start navigation.',
      data: {
        'type': 'ride_accepted',
        'passengerName': passengerName,
        'fare': fare,
        'rideId': rideId,
      },
    );
  }

  // Real Event: Driver arrives at Pickup location
  static Future<void> notifyPassengerDriverArrived({
    required String passengerId,
    required String driverName,
    required String rideId,
  }) async {
    await notifyUser(
      targetUserId: passengerId,
      title: '📍 Driver Has Arrived!',
      body: 'Driver $driverName is waiting at your pickup location.',
      data: {
        'type': 'driver_arrived',
        'driverName': driverName,
        'rideId': rideId,
      },
    );
  }

  // Real Event: Ride Completed
  static Future<void> notifyPassengerRideCompleted({
    required String passengerId,
    required String driverName,
    required String rideId,
  }) async {
    await notifyUser(
      targetUserId: passengerId,
      title: '🏁 Ride Completed!',
      body: 'Thank you for riding with $driverName! Tap to rate your experience.',
      data: {
        'type': 'ride_completed',
        'driverName': driverName,
        'rideId': rideId,
      },
    );
  }

  // Real Event: Ride Cancelled
  static Future<void> notifyRideCancelled({
    required String recipientId,
    required String rideId,
    String? reason,
  }) async {
    await notifyUser(
      targetUserId: recipientId,
      title: '❌ Ride Cancelled',
      body: reason ?? 'The ride request has been cancelled.',
      data: {
        'type': 'ride_cancelled',
        'rideId': rideId,
      },
    );
  }

  // Real Event: In-App Chat message sent
  static Future<void> notifyRecipientNewChatMessage({
    required String recipientId,
    required String senderName,
    required String messageText,
    required String rideId,
  }) async {
    await notifyUser(
      targetUserId: recipientId,
      title: '💬 New Message from $senderName',
      body: messageText,
      data: {
        'type': 'chat',
        'sender': senderName,
        'rideId': rideId,
      },
    );
  }

  // Real Event: Broadcast New Ride Request to Online Drivers
  static Future<void> notifyNearbyDriversNewRide({
    required String pickup,
    required String destination,
    required String fare,
    required String rideId,
  }) async {
    try {
      final driversSnap = await FirebaseFirestore.instance
          .collection('drivers')
          .where('isOnline', isEqualTo: true)
          .get();

      for (var doc in driversSnap.docs) {
        final driverId = doc.id;
        await notifyUser(
          targetUserId: driverId,
          title: '🚖 New Ride Request Nearby!',
          body: '$pickup → $destination (PKR $fare)',
          data: {
            'type': 'new_ride_request',
            'rideId': rideId,
            'pickup': pickup,
            'destination': destination,
            'fare': fare,
          },
        );
      }
    } catch (e) {
      debugPrint("Error notifying drivers about new ride: $e");
    }
  }

  /// Save or update FCM Token in Firestore & Realtime Database for current logged in user/driver
  static Future<void> saveTokenToDatabase(String userId, {String? role}) async {
    if (userId.isEmpty) return;

    if (role != null && role.isNotEmpty) {
      _currentRole = role;
    }

    try {
      String? token = await _messaging.getToken();
      if (token != null && token.isNotEmpty) {
        debugPrint("Saving FCM Token for User [$userId]: $token");

        // Update in Firestore users collection
        final userDoc = FirebaseFirestore.instance.collection('users').doc(userId);
        final userSnap = await userDoc.get();
        if (userSnap.exists) {
          await userDoc.update({'fcmToken': token});
        }

        // Update in Firestore drivers collection if exists
        final driverDoc = FirebaseFirestore.instance.collection('drivers').doc(userId);
        final driverSnap = await driverDoc.get();
        if (driverSnap.exists) {
          await driverDoc.update({'fcmToken': token});
        }

        // Update in Realtime Database for instant lookup
        try {
          await rtdb.FirebaseDatabase.instance.ref('users/$userId/fcmToken').set(token);
          await rtdb.FirebaseDatabase.instance.ref('drivers/$userId/fcmToken').set(token);
        } catch (_) {}
      }

      // Also start real-time notifications listener for this user
      listenToUserNotifications(userId);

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
        try {
          await rtdb.FirebaseDatabase.instance.ref('users/$userId/fcmToken').set(newToken);
          await rtdb.FirebaseDatabase.instance.ref('drivers/$userId/fcmToken').set(newToken);
        } catch (_) {}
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
      debugPrint("Sending Remote Push Notification to FCM Token: $targetToken");
      debugPrint("Title: $title | Body: $body");

      final url = Uri.parse('https://fcm.googleapis.com/fcm/send');
      await http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'to': targetToken,
          'priority': 'high',
          'notification': {
            'title': title,
            'body': body,
            'sound': 'default',
          },
          'data': data ?? {},
        }),
      );
    } catch (e) {
      debugPrint("Error sending push notification via HTTP: $e");
    }
  }
}

/* ============================================================
   IN-APP NOTIFICATIONS TEST SCREEN (FOR FYP DEMO)
============================================================ */
class TestNotificationsScreen extends StatelessWidget {
  const TestNotificationsScreen({super.key});

  void _triggerTest(
    BuildContext context,
    Future<void> Function() testFn,
    String msg,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    await testFn();
    messenger.showSnackBar(
      SnackBar(
        content: Text(msg, style: const TextStyle(fontWeight: FontWeight.bold)),
        backgroundColor: const Color(0xFF0C3D2B),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF061116),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text(
          'Notifications Test Panel',
          style: TextStyle(fontWeight: FontWeight.w900, fontSize: 18),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(18),
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF0A181D),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFB7FF18).withValues(alpha: 0.3)),
            ),
            child: const Row(
              children: [
                Icon(Icons.notifications_active_rounded,
                    color: Color(0xFFB7FF18), size: 28),
                SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Tap any button below to trigger and test different ride notifications live on this device.',
                    style: TextStyle(color: Colors.white70, fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          const Text(
            'AVAILABLE TEST NOTIFICATIONS',
            style: TextStyle(
              color: Color(0xFFB7FF18),
              fontSize: 12,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.4,
            ),
          ),
          const SizedBox(height: 12),

          _testTile(
            icon: Icons.local_taxi_rounded,
            title: '1. New Ride Request Alert',
            subtitle: 'Triggers "New Ride Request" alert for Drivers',
            onTap: () => _triggerTest(
              context,
              () => NotificationService.showBannerNotification(
                title: '🚖 New Ride Request Nearby!',
                body: 'Main Market, Gulberg → Airport Terminal 1 (PKR 850)',
                data: {'type': 'new_ride_request', 'rideId': 'demo_ride'},
              ),
              'Ride Request Notification Sent!',
            ),
          ),
          _testTile(
            icon: Icons.attach_money_rounded,
            title: '2. Driver Fare Bid Alert',
            subtitle: 'Triggers "New Fare Offer" alert for Passenger',
            onTap: () => _triggerTest(
              context,
              () => NotificationService.showBannerNotification(
                title: '💰 New Fare Offer Received!',
                body: 'Driver Ali Driver offered PKR 500 for your ride request.',
                data: {'type': 'fare_bid', 'rideId': 'demo_ride'},
              ),
              'Fare Bid Notification Sent!',
            ),
          ),
          _testTile(
            icon: Icons.check_circle_outline_rounded,
            title: '3. Ride Accepted Alert',
            subtitle: 'Triggers "Ride Accepted" notification for Driver',
            onTap: () => _triggerTest(
              context,
              () => NotificationService.showBannerNotification(
                title: '✅ Ride Offer Accepted!',
                body: 'Passenger Ahmed Passenger accepted your bid of PKR 500.',
                data: {'type': 'ride_accepted', 'rideId': 'demo_ride'},
              ),
              'Ride Accepted Notification Sent!',
            ),
          ),
          _testTile(
            icon: Icons.location_on_rounded,
            title: '4. Driver Arrived Alert',
            subtitle: 'Triggers "Driver Arrived" alert for Passenger',
            onTap: () => _triggerTest(
              context,
              () => NotificationService.showBannerNotification(
                title: '📍 Driver Has Arrived!',
                body: 'Driver Ali Driver is waiting at your pickup location.',
                data: {'type': 'driver_arrived', 'rideId': 'demo_ride'},
              ),
              'Driver Arrived Notification Sent!',
            ),
          ),
          _testTile(
            icon: Icons.chat_bubble_outline_rounded,
            title: '5. In-App Chat Message Alert',
            subtitle: 'Triggers "New Chat Message" alert',
            onTap: () => _triggerTest(
              context,
              () => NotificationService.showBannerNotification(
                title: '💬 New Message from Ali Driver',
                body: 'I am waiting right outside the main gate.',
                data: {'type': 'chat', 'rideId': 'demo_ride'},
              ),
              'Chat Message Notification Sent!',
            ),
          ),
        ],
      ),
    );
  }

  Widget _testTile({
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
    Color? color,
  }) {
    final activeColor = color ?? const Color(0xFFB7FF18);
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: const Color(0xFF0A181D),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.white10),
      ),
      child: ListTile(
        onTap: onTap,
        leading: Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: activeColor.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Icon(icon, color: activeColor),
        ),
        title: Text(
          title,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w800,
            fontSize: 15,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: const TextStyle(color: Colors.white54, fontSize: 12),
        ),
        trailing: Icon(Icons.send_rounded, color: activeColor, size: 18),
      ),
    );
  }
}
