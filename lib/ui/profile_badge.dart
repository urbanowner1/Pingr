import 'package:flutter/material.dart';
import '../data/cloud_store.dart';
import '../data/profile_badges.dart';
import '../data/models.dart';
import '../data/session.dart';

final _directories = Expando<({int actor, ProfileBadgeDirectory directory})>();

/// No username heuristics, no trust in cached profiles, no write API.
class PublicProfileBadge extends StatelessWidget {
  final int? userId;
  const PublicProfileBadge(this.userId, {super.key});

  @override
  Widget build(BuildContext context) {
    final session = context
        .dependOnInheritedWidgetOfExactType<Scope>()
        ?.notifier;
    final store = session?.store, actor = session?.active?.id, id = userId;
    if (session == null ||
        store is! CloudStore ||
        actor == null ||
        store.actor != actor ||
        id == null ||
        id < 1 ||
        id > 9007199254740991) {
      return const SizedBox.shrink();
    }
    var cached = _directories[store];
    if (cached == null || cached.actor != actor) {
      bool current() =>
          identical(session.store, store) &&
          session.active?.id == actor &&
          store.actor == actor &&
          session.foreground;
      final directory = ProfileBadgeDirectory((ids) async {
        if (!current()) return null;
        final result = await store.rpc('profile_badges', {'p_user_ids': ids});
        return current() ? result : null;
      });
      cached = (actor: actor, directory: directory);
      _directories[store] = cached;
    }
    return ProfileBadgeSlot(directory: cached.directory, id: id);
  }
}

class ProfileBadgeSlot extends StatefulWidget {
  final ProfileBadgeDirectory directory;
  final int id;
  const ProfileBadgeSlot({
    super.key,
    required this.directory,
    required this.id,
  });

  @override
  State<ProfileBadgeSlot> createState() => _ProfileBadgeSlotState();
}

class _ProfileBadgeSlotState extends State<ProfileBadgeSlot> {
  late ProfileBadge value;
  void _update(ProfileBadge next) {
    if (mounted) setState(() => value = next);
  }

  @override
  void initState() {
    super.initState();
    value = widget.directory.watch(widget.id, _update);
  }

  @override
  void didUpdateWidget(ProfileBadgeSlot old) {
    super.didUpdateWidget(old);
    if (old.directory == widget.directory && old.id == widget.id) return;
    old.directory.release(old.id, _update);
    value = widget.directory.watch(widget.id, _update);
  }

  @override
  void dispose() {
    widget.directory.release(widget.id, _update);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ProfileBadgeMark(value);
}

class ProfileBadgeMark extends StatelessWidget {
  final ProfileBadge badge;
  const ProfileBadgeMark(this.badge, {super.key});

  @override
  Widget build(BuildContext context) {
    if (badge == ProfileBadge.none) return const SizedBox.shrink();
    final verified = badge == ProfileBadge.verified;
    final label = verified
        ? 'Подтверждённый аккаунт Pingr'
        : 'SCAM: предупреждение о мошенничестве';
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(left: 5),
      child: Semantics(
        label: label,
        excludeSemantics: true,
        child: Tooltip(
          message: label,
          excludeFromSemantics: true,
          child: verified
              ? Icon(
                  Icons.verified_rounded,
                  size: 18,
                  color: scheme.brightness == Brightness.dark
                      ? const Color(0xFF67AEFF)
                      : const Color(0xFF126ACC),
                )
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: scheme.errorContainer,
                    border: Border.all(color: scheme.error),
                    borderRadius: BorderRadius.circular(5),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    child: Text(
                      'SCAM',
                      style: TextStyle(
                        color: scheme.onErrorContainer,
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        letterSpacing: .5,
                      ),
                    ),
                  ),
                ),
        ),
      ),
    );
  }
}

/// Keep the mark adjacent to short names; truncate only the name in narrow rows.
class NameWithBadge extends StatelessWidget {
  final String name;
  final Widget? badge;
  final TextStyle? style;
  final bool center;
  const NameWithBadge({
    super.key,
    required this.name,
    this.badge,
    this.style,
    this.center = false,
  });

  @override
  Widget build(BuildContext context) => Row(
    mainAxisAlignment: center
        ? MainAxisAlignment.center
        : MainAxisAlignment.start,
    children: [
      Flexible(
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: style,
        ),
      ),
      if (badge != null) badge!,
    ],
  );
}
