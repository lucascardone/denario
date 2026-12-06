import 'package:flutter/material.dart';

/// Icons the user can pick for a category. Names are stored in the DB.
/// Const [IconData] only, so icon tree-shaking keeps working.
const Map<String, IconData> kCategoryIcons = {
  'shopping_cart': Icons.shopping_cart,
  'restaurant': Icons.restaurant,
  'directions_bus': Icons.directions_bus,
  'bolt': Icons.bolt,
  'home': Icons.home,
  'local_hospital': Icons.local_hospital,
  'local_bar': Icons.local_bar,
  'subscriptions': Icons.subscriptions,
  'people': Icons.people,
  'more_horiz': Icons.more_horiz,
  'payments': Icons.payments,
  'call_received': Icons.call_received,
  'add_card': Icons.add_card,
  'trending_up': Icons.trending_up,
  // Extra set to pick from when creating categories.
  'local_cafe': Icons.local_cafe,
  'fastfood': Icons.fastfood,
  'directions_car': Icons.directions_car,
  'local_gas_station': Icons.local_gas_station,
  'flight': Icons.flight,
  'school': Icons.school,
  'fitness_center': Icons.fitness_center,
  'pets': Icons.pets,
  'checkroom': Icons.checkroom,
  'child_care': Icons.child_care,
  'movie': Icons.movie,
  'sports_esports': Icons.sports_esports,
  'card_giftcard': Icons.card_giftcard,
  'build': Icons.build,
  'phone_android': Icons.phone_android,
  'wifi': Icons.wifi,
  'savings': Icons.savings,
  'work': Icons.work,
  'medication': Icons.medication,
  'beach_access': Icons.beach_access,
  'receipt_long': Icons.receipt_long,
};

/// Names offered in the category editor, in display order.
final List<String> kSelectableCategoryIcons = List.unmodifiable(
  kCategoryIcons.keys,
);

IconData categoryIcon(String name) => kCategoryIcons[name] ?? Icons.label;

/// Palette offered in the category editor (ARGB).
const List<int> kCategoryColors = [
  0xFF4CAF50,
  0xFFFF7043,
  0xFF42A5F5,
  0xFFFFCA28,
  0xFF8D6E63,
  0xFFEF5350,
  0xFFAB47BC,
  0xFF26C6DA,
  0xFF5C6BC0,
  0xFF90A4AE,
  0xFFEC407A,
  0xFF7CB342,
];
