import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/product.dart';

const _menuCacheKey = 'kotemal_menu_cache_v1';

List<Product> _parseProducts(dynamic response) {
  return (response as List<dynamic>)
      .map((item) => Product.fromMap(item as Map<String, dynamic>))
      .toList();
}

final menuListProvider = StreamProvider<List<Product>>((ref) async* {
  final preferences = await SharedPreferences.getInstance();
  var hasCachedProducts = false;
  final cachedMenu = preferences.getString(_menuCacheKey);

  if (cachedMenu != null) {
    try {
      final cachedProducts = _parseProducts(jsonDecode(cachedMenu));
      hasCachedProducts = true;
      yield cachedProducts;
    } catch (_) {
      // Una caché inválida no debe impedir la consulta del catálogo.
    }
  }

  try {
    final response = await Supabase.instance.client
        .from('products')
        .select(
          'id, name, category, description, price, image_url, is_available, product_customizations(type, price, is_available)',
        )
        .eq('is_available', true)
        .order('category', ascending: true);

    final products = _parseProducts(response);
    try {
      await preferences.setString(_menuCacheKey, jsonEncode(response));
    } catch (_) {
      // El catálogo actualizado sigue siendo válido aunque falle la caché.
    }
    yield products;
  } catch (_) {
    // Sin conexión, conserva el último catálogo válido emitido desde disco.
    if (!hasCachedProducts) rethrow;
  }
});
