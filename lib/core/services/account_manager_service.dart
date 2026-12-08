import 'dart:convert';

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SavedAccount {
  final String email;
  String password;
  final String label; // Ej. "Administrador", "Repartidor", "Cliente"

  SavedAccount({
    required this.email,
    required this.password,
    required this.label,
  });

  Map<String, dynamic> toJson() => {
        'email': email,
        'password': password,
        'label': label,
      };

  factory SavedAccount.fromJson(Map<String, dynamic> json) => SavedAccount(
        email: json['email'] ?? '',
        password: json['password'] ?? '',
        label: json['label'] ?? '',
      );
}

/// Administra las cuentas recordadas para el autocompletado del login.
///
/// - En Web se usa `SharedPreferences` (localStorage) y **nunca** se guarda la
///   contraseña: solo el correo y la etiqueta, para que el usuario la escriba.
/// - En Android (y demás plataformas nativas) la lista se guarda cifrada con
///   `flutter_secure_storage`, cuya llave vive en el Keystore del dispositivo.
class AccountManagerService {
  static const _key = 'saved_accounts_list';

  /// Almacenamiento cifrado. En Android todas las versiones recientes de
  /// `flutter_secure_storage` cifran con AES-GCM y protegen la llave con el
  /// Android Keystore (la antigua opción `encryptedSharedPreferences` fue
  /// retirada porque Jetpack Security quedó obsoleto).
  static const _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(),
  );

  static Future<List<SavedAccount>> getSavedAccounts() async {
    final jsonString = await _readRaw();
    if (jsonString == null || jsonString.isEmpty) return [];

    late final List<SavedAccount> accounts;
    try {
      final List decoded = jsonDecode(jsonString);
      accounts = decoded.map((e) => SavedAccount.fromJson(e)).toList();
    } catch (_) {
      return [];
    }

    // En Web las contraseñas no se persisten; se limpian también los datos que
    // hayan quedado en texto plano de versiones anteriores.
    if (kIsWeb) {
      for (final account in accounts) {
        account.password = '';
      }
      final sanitized = _encode(accounts);
      if (sanitized != jsonString) {
        await _writeRaw(sanitized);
      }
    }

    return accounts;
  }

  static Future<void> saveAccount(SavedAccount account) async {
    final accounts = await getSavedAccounts();
    // Evitar duplicados por correo
    accounts.removeWhere((a) => a.email.toLowerCase() == account.email.toLowerCase());
    accounts.insert(0, account);

    await _writeRaw(_encode(accounts));
  }

  static Future<void> updatePassword(String email, String newPassword) async {
    // En Web no se almacenan contraseñas, así que no hay nada que actualizar.
    if (kIsWeb) return;

    final accounts = await getSavedAccounts();
    var updated = false;
    for (final account in accounts) {
      if (account.email.toLowerCase() == email.toLowerCase()) {
        account.password = newPassword;
        updated = true;
      }
    }
    if (!updated) return;

    await _writeRaw(_encode(accounts));
  }

  static Future<void> removeAccount(String email) async {
    final accounts = await getSavedAccounts();
    accounts.removeWhere((a) => a.email.toLowerCase() == email.toLowerCase());

    await _writeRaw(_encode(accounts));
  }

  /// Serializa la lista omitiendo las contraseñas cuando corre en Web.
  static String _encode(List<SavedAccount> accounts) {
    final encoded = accounts.map((account) {
      final json = account.toJson();
      if (kIsWeb) json['password'] = '';
      return json;
    }).toList();
    return jsonEncode(encoded);
  }

  static Future<String?> _readRaw() async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_key);
    }

    try {
      final stored = await _secureStorage.read(key: _key);
      if (stored != null) return stored;
    } catch (_) {
      // Keystore no disponible (por ejemplo, en pruebas): seguir con la
      // migración desde SharedPreferences si existiera.
    }

    return _migrateLegacyAccounts();
  }

  static Future<void> _writeRaw(String encoded) async {
    if (kIsWeb) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, encoded);
      return;
    }

    try {
      await _secureStorage.write(key: _key, value: encoded);
    } catch (_) {
      // Si el almacenamiento seguro falla no se guarda en texto plano.
    }
  }

  /// Migra las cuentas guardadas en texto plano por versiones anteriores
  /// (`SharedPreferences`) al almacenamiento cifrado y borra el rastro.
  static Future<String?> _migrateLegacyAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getString(_key);
    if (legacy == null || legacy.isEmpty) return null;

    try {
      await _secureStorage.write(key: _key, value: legacy);
      await prefs.remove(_key);
      return legacy;
    } catch (_) {
      return null;
    }
  }
}
