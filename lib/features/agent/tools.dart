import 'package:fl_clash/enum/enum.dart';

class AgentStatus {
  const AgentStatus({
    required this.profileId,
    required this.mode,
    required this.core,
    required this.started,
  });

  final int? profileId;
  final Mode mode;
  final CoreStatus core;
  final bool started;

  Map<String, Object> summary() => {
    'hasProfile': profileId != null,
    'configuredMode': mode.name,
    'core': core.name,
    'started': started,
  };

  ModeProposal? propose(Mode target) {
    final id = profileId;
    if (id == null || mode == target) return null;
    return ModeProposal._(id, mode, target);
  }
}

class ModeProposal {
  const ModeProposal._(this._profileId, this.from, this.to);

  final int _profileId;
  final Mode from;
  final Mode to;

  bool validFor(AgentStatus status) =>
      status.profileId == _profileId && status.mode == from;

  ModeProposal? confirm(AgentStatus current, void Function(Mode) change) {
    if (!validFor(current)) return null;
    change(to);
    return ModeProposal._(_profileId, to, from);
  }
}
