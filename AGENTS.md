# AGENTS.md

## Repo state
- Single-package Flutter app (`kotemal_app`), Dart `^3.12.2`, Flutter 3.44.9 stable. Git repo on `feature/nuevas-mejoras`, origin `github.com/LDavidCastro/kotemal_app`.
- No CI, pre-commit hooks, or model codegen (`build_runner`/`freezed`/`json_serializable`). `flutter_lints` v6 uses stock rules; `flutter_native_splash` generates native launch resources.
- `lib/main.dart` wraps the app in `ProviderScope` and opens `SplashScreen`, which initializes Supabase, preloads the menu and fades into `MenuScreen`. Riverpod is used for the menu query and cart only; most screens are `StatefulWidget` + direct `Supabase.instance.client` calls. Navigation is imperative (no router package).
- Features are implemented under `lib/features/{auth,menu,cart,delivery,orders,admin}`; shared services/widgets live in `lib/core`. Empty `data`/`domain` folders still contain `.gitkeep`.

## Commands
- `flutter pub get`
- `flutter analyze` — keep clean; currently reports no issues.
- `flutter test` — currently passes; see Testing.
- Run with Supabase defines:
  `flutter run --dart-define=SUPABASE_URL=<url> --dart-define=SUPABASE_PUBLISHABLE_KEY=<publishable-key>`
- Single test: `flutter test test/widget_test.dart --plain-name "muestra la pantalla inicial de K'OTEMAL"`

## Supabase
- `ApiConstants` reads compile-time defines; `SupabaseService.initialize()` throws `StateError` if either is missing. With plain `flutter run`, `SplashScreen` shows a startup error and retry action instead of the menu.
- Use `publishableKey` (not deprecated `anonKey`) with `supabase_flutter`.
- Schema lives only in Supabase, not this repo. Queries assume:
  - `products(id, name, category, description, price, image_url, is_available)`
  - `product_customizations(id, product_id, name, description, type, price, is_available, variant_id)` where `type` is `removable|extra|variant`; `description` is optional and used for variant details such as "5 alitas"; for removables/extras, `variant_id` is null for general options or references the variant to which they apply
  - `ingredients(id, name, unit, purchase_price, purchase_quantity, unit_cost)`
  - `product_recipes(id, product_id, customization_id, ingredient_id, quantity)`; `customization_id` is null for the base recipe
  - `promo_banners(id, title, subtitle, image_url, product_id, is_active, sort_order)`; GIFs are uploaded unchanged to `menu-images`
  - `social_links(id, platform, label, url, reward_points, is_active)`; platforms are `instagram|facebook|tiktok|whatsapp`
  - `user_social_claims(user_id, social_link_id, created_at)`; enforce uniqueness on `(user_id, social_link_id)` so each reward is claimed once
  - `announcements(id, title, message, theme, bg_image_url, send_push_on_open, is_active, created_at)`; themes are `general|navidad|anio_nuevo|promo|san_valentin|independencia|noche_especial`, and publishing/activating one deactivates the others. Optional background images are uploaded unchanged to `menu-images`; clients watch active announcements through Supabase Realtime.
  - `profiles(id, full_name, phone, role, points, fcm_token)`; `fcm_token` stores the device token synchronized from FCM for staff and authenticated customers.
  - `orders(id, customer_id, total, status, estimated_ready_at, delivery_type, table_number, delivery_latitude, delivery_longitude, driver_latitude, driver_longitude, delivery_notes, customer_phone, customer_fcm_token, delivery_driver_id, guest_device_id, platform)`
  - `order_items(order_id, product_id, quantity, unit_price, notes)`
  - `store_settings(id, open_hour, open_minute, close_hour, close_minute, manual_override, report_phone_1, report_phone_2, business_phone)`; operational row `id = 1`, defaults to 17:00–22:00, `manual_override` = `auto|open|closed`, optional WhatsApp daily-report recipients in `report_phone_1`/`report_phone_2`, and the public contact number in `business_phone` (used by the `MenuScreen` contact button; 8-digit numbers get the `502` prefix for WhatsApp); only `admin` can edit them from `AdminHubScreen`, and `StoreHoursService.updateReportPhones()`/`updateBusinessPhone()` verify `profiles.role` before updating.
  - Storage bucket `menu-images`, read via public URLs.
- Conventional values: `profiles.role` = `cliente|cocinero|repartidor|admin`; order `status` = `pendiente|en cocina|listo|en camino|entregado|cancelado`; `delivery_type` = `local|para_llevar|domicilio` (Guatemala/Sololá context).
- Guest checkout inserts `customer_id: null`; RLS must allow anonymous order inserts and public menu/customization reads. Realtime uses `.stream(primaryKey: ['id'])` on `orders`/`profiles`/`announcements`.

## Testing
- Supabase is not initialized in widget tests. `test/widget_test.dart` pumps `CartScreen` under a `ProviderScope`; keep tests on Supabase-free widgets or mock `Supabase.instance` first. Guest checkout writes IDs through `GuestOrdersService.saveOrderId()` on both checkout paths.

## Gotchas
- `assets/images/logo.png` is used by the launcher icon and animated Flutter splash. `assets/images/logo_splash.png` contains the same logo centered at 62% with a transparent safe margin for native Android 12+ splash masks. Regenerate native launch resources with `dart run flutter_native_splash:create` after changing their configuration.
- Android background GPS is configured: foreground service (`GeolocatorLocationService`), `ACCESS_BACKGROUND_LOCATION`, notification, battery-optimization, and wake-lock permissions. iOS has only `NSLocationWhenInUseUsageDescription` and no `UIBackgroundModes`, so driver tracking is background-capable only on Android.
- Announcement cards in `MenuScreen` are visual-only; `OrderBackgroundMonitor` owns Realtime/lifecycle notifications and `announcement_background_worker.dart` runs the 15-minute Workmanager task `kotemal_announcements_sync`. They store `dismissed_announcement_id`/`notified_announcement_id` in SharedPreferences and use notification ID `9999`, `autoCancel: true`, with no foreground service or wake lock. Background isolates use the same compile-time Supabase credentials from `ApiConstants`.
- FCM lives in `lib/core/services/push_notification_service.dart`: `firebaseMessagingBackgroundHandler` is registered with `FirebaseMessaging.onBackgroundMessage` before `runApp`, `initialize()` runs from `_initializeSecondaryServices`, and `syncTokenWithSupabase()` stores `profiles.fcm_token` on login/token refresh. Checkout inserts `customer_fcm_token` (guest or registered) so `supabase/functions/send-push-notification` can target the device. Android requires `android/app/google-services.json`, the `com.google.gms.google-services` Gradle plugin, and the `kotemal_high_priority_alerts` channel created by `KotemalAlertForegroundService.ensureNotificationChannels()`.
- `UpdateService` can read GitHub Releases from `LDavidCastro/kotemal_app` and expects a `.apk` asset, but `AppUpdateCard` always returns `SizedBox.shrink()` so the Play Store version offers no external APK downloads. Android no longer declares `REQUEST_INSTALL_PACKAGES` or the `ota_update` FileProvider; desugaring remains enabled for `ota_update`.
- Android id/namespace are `com.kotemal.app`, matching the hardcoded map `userAgentPackageName`. Release builds use the `release` signing config populated from `android/key.properties` (`keyAlias`, `keyPassword`, `storeFile`, `storePassword`). The Firebase `google-services.json` must contain an Android client for the same package name.
- Platform folders are Flutter-generated; don't hand-edit `**/generated_plugin_registrant*` or `ios|macos/Flutter/ephemeral/`. `.metadata` marks `lib/main.dart` and `ios/Runner.xcodeproj/project.pbxproj` unmanaged.
- macOS entitlements include `network.client` and location; preserve both when editing `macos/Runner/*.entitlements`.
- UI copy and error messages are Spanish; prices use the Quetzal symbol `Q` (`Formatters.currency` default) and the restaurant base location is Sololá (`14.643973, -91.120232`).
