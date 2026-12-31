import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'shared.dart';
import '../data/cloud_store.dart';
import '../data/profile_badges.dart';
import '../data/models.dart';
import '../data/session.dart';

final _directories = Expando<({int actor, ProfileBadgeDirectory directory})>();

/// No username heuristics, no trust in cached profiles, no write API.
class PublicProfileBadge extends StatelessWidget {
  final int? userId;
  final Widget Function(BuildContext, ProfileIdentity)? builder;
  const PublicProfileBadge(this.userId, {super.key, this.builder});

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
      return builder?.call(context, emptyProfileIdentity) ?? const SizedBox.shrink();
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
    return ProfileBadgeSlot(directory: cached.directory, id: id, builder: builder);
  }
}

class ProfileBadgeSlot extends StatefulWidget {
  final ProfileBadgeDirectory directory;
  final int id;
  final Widget Function(BuildContext, ProfileIdentity)? builder;
  const ProfileBadgeSlot({
    super.key,
    required this.directory,
    required this.id,
    this.builder,
  });

  @override
  State<ProfileBadgeSlot> createState() => _ProfileBadgeSlotState();
}

class _ProfileBadgeSlotState extends State<ProfileBadgeSlot> {
  late ProfileIdentity value;
  void _update(ProfileIdentity next) {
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
  Widget build(BuildContext context) => widget.builder?.call(context, value) ?? ProfileIdentityMark(value);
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

class ProfileIdentityMark extends StatelessWidget {
  final ProfileIdentity identity;
  const ProfileIdentityMark(this.identity, {super.key});
  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      ProfileBadgeMark(identity.badge),
      if (identity.isAdmin && identity.badge != ProfileBadge.scam)
        const Padding(
          padding: EdgeInsets.only(left: 5),
          child: _StatusChip(label: 'Админ', icon: Icons.shield_outlined),
        ),
    ],
  );
}

class _StatusChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool premium;
  const _StatusChip({required this.label, required this.icon, this.premium = false});
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = premium
        ? (scheme.brightness == Brightness.dark ? const Color(0xFFCEB6FF) : const Color(0xFF663CB3))
        : scheme.primary;
    return Semantics(
      label: premium ? 'Активная подписка Pingr Premium' : 'Администратор Pingr',
      excludeSemantics: true,
      child: Container(
        decoration: BoxDecoration(
          color: ink.withValues(alpha: .10),
          border: Border.all(color: ink.withValues(alpha: .45)),
          borderRadius: BorderRadius.circular(20),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 12, color: ink),
          const SizedBox(width: 4),
          Text(label, style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 11)),
        ]),
      ),
    );
  }
}

/// One responsive profile header shared by settings and peer profiles.
class ProfileIdentityCard extends StatelessWidget {
  final User user;
  final ProfileIdentity? identity;
  final bool compact;
  const ProfileIdentityCard({super.key, required this.user, this.identity, this.compact = false});

  @override
  Widget build(BuildContext context) {
    if (identity != null) return _content(context, identity!);
    return PublicProfileBadge(user.id, builder: _content);
  }

  Widget _content(BuildContext context, ProfileIdentity status) {
    final c = Theme.of(context).colorScheme;
    final showStaff = status.isAdmin && status.badge != ProfileBadge.scam;
    final showPremium = status.premium && status.badge != ProfileBadge.scam;
    final content = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: compact ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      children: [
        NameWithBadge(
          name: user.displayName,
          center: !compact,
          badge: ProfileBadgeMark(status.badge),
          style: TextStyle(fontWeight: FontWeight.w800, fontSize: compact ? 17 : 23),
        ),
        const SizedBox(height: 3),
        Text('@${user.username}', maxLines: 1, overflow: TextOverflow.ellipsis,
          style: TextStyle(fontSize: compact ? 12 : 14, color: c.onSurfaceVariant)),
        if (showStaff || showPremium) ...[
          const SizedBox(height: 10),
          Wrap(
            spacing: 7, runSpacing: 6,
            alignment: compact ? WrapAlignment.start : WrapAlignment.center,
            children: [
              if (showStaff) const _StatusChip(label: 'Админ', icon: Icons.shield_outlined),
              if (showPremium) const _StatusChip(label: 'Premium', icon: Icons.auto_awesome, premium: true),
            ],
          ),
        ],
      ],
    );
    final avatar = Avatar(user: user, size: compact ? 60 : 100);
    return Container(
      padding: EdgeInsets.all(compact ? 14 : 22),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.outlineVariant),
        gradient: LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color.alphaBlend(c.primary.withValues(alpha: .12), c.surface), c.surfaceContainer],
        ),
      ),
      child: compact
          ? Row(children: [avatar, const SizedBox(width: 14), Expanded(child: content)])
          : Column(mainAxisSize: MainAxisSize.min, children: [avatar, const SizedBox(height: 16), content]),
    );
  }
}

/// Bind a fresh authorized result to both the profile ID and username.
Future<ProfileIdentity> freshProfileIdentity(Session session, User user) async {
  final store = session.store, viewer = session.active?.id;
  if (store is! CloudStore || viewer == null || viewer != store.actor) return emptyProfileIdentity;
  try {
    final rows = await store.findUsers(user.username);
    if (!identical(session.store, store) || viewer != session.active?.id || viewer != store.actor) return emptyProfileIdentity;
    return rows.where((u) => u.id == user.id && u.username.toLowerCase() == user.username.toLowerCase()).firstOrNull?.identity ?? emptyProfileIdentity;
  } catch (_) {
    return emptyProfileIdentity;
  }
}

Future<void> showProfileSummary(BuildContext context, User user) async {
  final future = freshProfileIdentity(Scope.of(context), user);
  await showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      contentPadding: const EdgeInsets.fromLTRB(18, 18, 18, 8),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 350),
        child: FutureBuilder<ProfileIdentity>(
          future: future,
          builder: (_, state) => ProfileIdentityCard(user: user, identity: state.data ?? emptyProfileIdentity),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: '@${user.username}'));
            if (dialog.mounted) Navigator.pop(dialog);
          }, child: const Text('Копировать имя')),
        TextButton(onPressed: () => Navigator.pop(dialog), child: const Text('Закрыть')),
      ],
    ),
  );
}
