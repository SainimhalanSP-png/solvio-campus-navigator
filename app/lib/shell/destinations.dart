import 'package:material_ui/material_ui.dart';

import '../account/inbox_screen.dart';
import '../account/profile_screen.dart';
import '../account/settings_screen.dart';
import '../admin/admin_screens.dart';
import '../campus/emergency_screen.dart';
import '../campus/transport_screen.dart';
import '../community/clubs_screen.dart';
import '../community/events_screen.dart';
import '../community/lost_found_screen.dart';
import '../community/threads_screen.dart';
import '../core/session.dart';
import '../productivity/files_screen.dart';
import '../productivity/focus_screen.dart';
import '../productivity/habits_screen.dart';
import '../productivity/notes_screen.dart';

/// A screen reachable from "More" and from universal search. Each role gets its own list, so a
/// student never sees teacher tools (and the server refuses them anyway).
class AppDestination {
  final String label;
  final IconData icon;
  final String keywords;
  final String group;
  final WidgetBuilder builder;
  const AppDestination(this.label, this.icon, this.group, this.builder, {this.keywords = ''});
}

List<AppDestination> appDestinations(Session s) {
  if (s.isPersonal) {
    return [
      AppDestination('Notes', Icons.sticky_note_2_outlined, 'Study', (_) => const NotesScreen(), keywords: 'write notebook'),
      AppDestination('Files', Icons.folder_outlined, 'Study', (_) => const FilesScreen(), keywords: 'locker pdf upload'),
      AppDestination('Focus timer', Icons.timer_outlined, 'Study', (_) => const FocusScreen(), keywords: 'pomodoro study timer'),
      AppDestination('Habits', Icons.check_circle_outline, 'Study', (_) => const HabitsScreen(), keywords: 'streak routine'),
      AppDestination('Inbox', Icons.notifications_outlined, 'You', (_) => const InboxScreen(), keywords: 'notifications'),
      AppDestination('Profile', Icons.person_outline, 'You', (_) => const ProfileScreen(), keywords: 'account password calendar'),
      AppDestination('Settings', Icons.settings_outlined, 'You', (_) => const SettingsScreen(), keywords: 'theme dark reminders'),
    ];
  }
  final personal = s.isAdmin
      ? const <AppDestination>[]
      : [
          AppDestination('Notes', Icons.sticky_note_2_outlined, 'Study', (_) => const NotesScreen(), keywords: 'write notebook'),
          AppDestination('Files', Icons.folder_outlined, 'Study', (_) => const FilesScreen(), keywords: 'locker pdf upload summary summarise'),
          AppDestination('Focus timer', Icons.timer_outlined, 'Study', (_) => const FocusScreen(), keywords: 'pomodoro study timer focus mode'),
          AppDestination('Habits', Icons.check_circle_outline, 'Study', (_) => const HabitsScreen(), keywords: 'streak routine'),
        ];
  return [
    ...personal,
    AppDestination('Events', Icons.event_outlined, 'Community', (_) => const EventsScreen(), keywords: 'rsvp workshop talk fest'),
    AppDestination('Clubs', Icons.diversity_3_outlined, 'Community', (_) => const ClubsScreen(), keywords: 'society team join'),
    AppDestination('Lost & found', Icons.manage_search, 'Community', (_) => const LostFoundScreen(), keywords: 'lost found missing claim'),
    AppDestination('Chats', Icons.chat_bubble_outline_rounded, 'Community', (_) => const ThreadsScreen(), keywords: 'messages private chat requests claim'),
    AppDestination('Transport', Icons.directions_bus_outlined, 'Campus', (_) => const TransportScreen(), keywords: 'bus shuttle timings'),
    AppDestination('Emergency & safety', Icons.health_and_safety_outlined, 'Campus', (_) => const EmergencyScreen(), keywords: 'sos help security ambulance alert'),
    if (s.isAdmin) ...[
      AppDestination('Add people', Icons.person_add_alt_outlined, 'Manage', (_) => const AddPeopleScreen(), keywords: 'accounts users students teachers import'),
      AppDestination('Institution settings', Icons.apartment_outlined, 'Manage', (_) => const InstitutionSettingsScreen(), keywords: 'join code grade scale term'),
      AppDestination('Courses & people', Icons.groups_2_outlined, 'Manage', (_) => const AdminCoursesScreen(), keywords: 'enrol users teachers'),
      AppDestination('Campus map editor', Icons.edit_location_alt_outlined, 'Manage', (_) => const AdminMapScreen(), keywords: 'maintenance lift blocked checkpoint qr'),
      AppDestination('Alerts & notices', Icons.campaign_outlined, 'Manage', (_) => const AdminAlertsScreen(), keywords: 'announcement safety alert transport notice'),
    ],
    AppDestination('Inbox', Icons.notifications_outlined, 'You', (_) => const InboxScreen(), keywords: 'notifications'),
    AppDestination('Profile', Icons.person_outline, 'You', (_) => const ProfileScreen(), keywords: 'account id password calendar'),
    AppDestination('Settings', Icons.settings_outlined, 'You', (_) => const SettingsScreen(), keywords: 'theme dark accessibility reminders preferences'),
  ];
}
