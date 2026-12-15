import 'package:material_ui/material_ui.dart';

import 'graph.dart';

/// Icon + colour per place category, used on the map, in search results and lists.
class PoiStyle {
  final IconData icon;
  final Color color;
  final String label;
  const PoiStyle(this.icon, this.color, this.label);

  static PoiStyle of(PoiCategory c) => switch (c) {
        PoiCategory.classroom => const PoiStyle(Icons.meeting_room_outlined, Color(0xFF1F4E5F), 'Classroom'),
        PoiCategory.lab => const PoiStyle(Icons.science_outlined, Color(0xFF5B5F97), 'Lab'),
        PoiCategory.block => const PoiStyle(Icons.apartment_outlined, Color(0xFF3D5A80), 'Building'),
        PoiCategory.food => const PoiStyle(Icons.restaurant_outlined, Color(0xFFB5651D), 'Food'),
        PoiCategory.restroom => const PoiStyle(Icons.wc_outlined, Color(0xFF33658A), 'Restroom'),
        PoiCategory.atm => const PoiStyle(Icons.local_atm_outlined, Color(0xFF2E7D5B), 'ATM'),
        PoiCategory.firstAid => const PoiStyle(Icons.medical_services_outlined, Color(0xFFB3412F), 'Health'),
        PoiCategory.library => const PoiStyle(Icons.local_library_outlined, Color(0xFF7A4E2D), 'Library'),
        PoiCategory.printing => const PoiStyle(Icons.print_outlined, Color(0xFF6B705C), 'Printing'),
        PoiCategory.parking => const PoiStyle(Icons.local_parking_outlined, Color(0xFF3D5A80), 'Parking'),
        PoiCategory.busStop => const PoiStyle(Icons.directions_bus_outlined, Color(0xFF9A6410), 'Bus stop'),
        PoiCategory.amenity => const PoiStyle(Icons.place_outlined, Color(0xFF55616A), 'Place'),
        PoiCategory.water => const PoiStyle(Icons.water_drop_outlined, Color(0xFF2F6690), 'Water'),
        PoiCategory.studySpace => const PoiStyle(Icons.menu_book_outlined, Color(0xFF2E7D5B), 'Study space'),
        PoiCategory.office => const PoiStyle(Icons.badge_outlined, Color(0xFF55616A), 'Office'),
        PoiCategory.auditorium => const PoiStyle(Icons.theater_comedy_outlined, Color(0xFF8E3B46), 'Auditorium'),
        PoiCategory.sports => const PoiStyle(Icons.sports_soccer_outlined, Color(0xFF2E7D5B), 'Sports'),
        PoiCategory.shop => const PoiStyle(Icons.storefront_outlined, Color(0xFF9A6410), 'Shop'),
      };
}

/// The "nearby" shortcuts on the map and home screen.
const nearbyCategories = <(String, IconData, List<PoiCategory>)>[
  ('Restrooms', Icons.wc_outlined, [PoiCategory.restroom]),
  ('Water', Icons.water_drop_outlined, [PoiCategory.water]),
  ('Food', Icons.restaurant_outlined, [PoiCategory.food]),
  ('Study spaces', Icons.menu_book_outlined, [PoiCategory.studySpace]),
  ('Printing', Icons.print_outlined, [PoiCategory.printing]),
  ('ATM', Icons.local_atm_outlined, [PoiCategory.atm]),
  ('Medical', Icons.medical_services_outlined, [PoiCategory.firstAid]),
  ('Library', Icons.local_library_outlined, [PoiCategory.library]),
];
