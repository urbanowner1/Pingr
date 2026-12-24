import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../data/i18n.dart';
import '../data/polls.dart';

/// Inline poll card rendered inside the message timeline.
///
/// Reads the live [Poll] snapshot from [PollController]; every vote change
/// rebuilds the bars because the controller notifies its listeners and the
/// parent timeline is an [AnimatedBuilder] over it.
class PollCard extends StatelessWidget {
  final Poll poll;
  final PollController controller;
  final bool mine;
  final Color foreground;

  const PollCard({
    super.key,
    required this.poll,
    required this.controller,
    required this.mine,
    required this.foreground,
  });

  int get _total => poll.options.fold(0, (sum, o) => sum + o.votes);

  double _share(PollOption o) {
    final total = _total;
    if (total <= 0) return 0;
    return (o.votes / total).clamp(0.0, 1.0).toDouble();
  }

  String _counter(Strings s) {
    final total = poll.voters > 0 ? poll.voters : _total;
    if (total <= 0) return s.pollNoVotes;
    if (total == 1) return s.pollVotesOne;
    return s.pollVotes(total);
  }

  Future<void> _vote(BuildContext context, int option) async {
    if (poll.closed) return;
    try {
      await controller.vote(poll.id, option);
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.s.t('poll_error'))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = context.s;
    final scheme = Theme.of(context).colorScheme;
    final accent = foreground == Colors.transparent
        ? scheme.primary
        : Color.alphaBlend(foreground.withValues(alpha: .25), scheme.primary);
    final subtle = foreground.withValues(alpha: .16);

    return SizedBox(
      width: 320,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            poll.question,
            style: TextStyle(
              color: foreground,
              fontSize: 15,
              fontWeight: FontWeight.w600,
              height: 1.25,
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Icon(
                poll.closed
                    ? CupertinoIcons.lock
                    : poll.anonymous
                    ? CupertinoIcons.eye_slash
                    : Icons.poll_outlined,
                size: 13,
                color: foreground.withValues(alpha: .7),
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  poll.closed
                      ? s.t('poll_closed')
                      : poll.anonymous
                      ? s.t('poll_anonymous')
                      : poll.multiple
                      ? s.t('poll_multiple')
                      : s.t('poll_single'),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground.withValues(alpha: .7),
                    fontSize: 11,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          for (final option in poll.options)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: _OptionBar(
                option: option,
                share: _share(option),
                foreground: foreground,
                accent: accent,
                subtle: subtle,
                closed: poll.closed,
                busy: controller.isBusy(poll.id),
                onTap: () => _vote(context, option.index),
              ),
            ),
          const SizedBox(height: 2),
          Row(
            children: [
              Text(
                _counter(s),
                style: TextStyle(
                  color: foreground.withValues(alpha: .72),
                  fontSize: 11,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const Spacer(),
              if (!poll.closed && poll.mine.isNotEmpty)
                Text(
                  s.t('poll_voted'),
                  style: TextStyle(
                    color: accent,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _OptionBar extends StatelessWidget {
  final PollOption option;
  final double share;
  final Color foreground;
  final Color accent;
  final Color subtle;
  final bool closed;
  final bool busy;
  final VoidCallback onTap;

  const _OptionBar({
    required this.option,
    required this.share,
    required this.foreground,
    required this.accent,
    required this.subtle,
    required this.closed,
    required this.busy,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final percent = (share * 100).round();
    return Semantics(
      button: !closed,
      selected: option.mine,
      label: '${option.text}: $percent%',
      child: InkWell(
        key: ValueKey('poll-option-${option.index}'),
        borderRadius: BorderRadius.circular(10),
        onTap: closed || busy ? null : onTap,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Stack(
            children: [
              Container(height: 38, color: subtle),
              FractionallySizedBox(
                widthFactor: share,
                child: Container(
                  height: 38,
                  color: accent.withValues(alpha: .38),
                ),
              ),
              SizedBox(
                height: 38,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      if (option.mine)
                        Padding(
                          padding: const EdgeInsets.only(right: 6),
                          child: Icon(
                            CupertinoIcons.checkmark_alt,
                            size: 14,
                            color: foreground,
                          ),
                        ),
                      Expanded(
                        child: Text(
                          option.text,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: foreground,
                            fontSize: 13,
                            fontWeight: option.mine
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      Text(
                        option.votes > 0 ? '$percent%' : '',
                        style: TextStyle(
                          color: foreground.withValues(alpha: .8),
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
