import 'package:fl_clash/common/common.dart';
import 'package:fl_clash/features/agent/client.dart';
import 'package:fl_clash/features/form/form.dart';
import 'package:fl_clash/ui/ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

class AgentSettingsForm extends StatefulWidget {
  const AgentSettingsForm({super.key, required this.settings});

  final AgentSettings? settings;

  @override
  State<AgentSettingsForm> createState() => _AgentSettingsFormState();
}

class _AgentSettingsFormState extends State<AgentSettingsForm> {
  late final _url = TextEditingController(text: widget.settings?.baseUrl);
  late final _model = TextEditingController(text: widget.settings?.model);
  late final _key = TextEditingController(text: widget.settings?.key);
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _url.dispose();
    _model.dispose();
    _key.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    final settings = AgentSettings(
      baseUrl: _url.text.trim(),
      model: _model.text.trim(),
      key: _key.text.trim(),
    );
    final l = context.appLocalizations;
    if (settings.endpoint == null) {
      setState(() => _error = l.agentInvalid);
      return;
    }
    setState(() => _saving = true);
    try {
      final saved = await preferences.saveAgentModel(
        settings.baseUrl,
        settings.model,
      );
      if (!mounted) return;
      if (saved) {
        Navigator.of(context).pop(settings);
        return;
      }
    } catch (_) {
      if (!mounted) return;
    }
    setState(() {
      _saving = false;
      _error = l.error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l = context.appLocalizations;
    return FormPage(
      title: l.agentSetup,
      onSave: _save,
      saving: _saving,
      error: _error,
      children: [
        generateSection(
          footer: l.agentSettingsHelp,
          last: true,
          items: [
            FormRow(
              title: l.agentUrl,
              trailing: FormRowTextField(
                controller: _url,
                hintText: 'https://api.openai.com/v1',
                keyboardType: TextInputType.url,
                autocorrect: false,
                enableIMEPersonalizedLearning: false,
                textInputAction: TextInputAction.next,
                onChanged: (_) => _key.clear(),
              ),
            ),
            FormRow(
              title: l.agentModel,
              trailing: FormRowTextField(
                controller: _model,
                hintText: l.required,
                autocorrect: false,
                textInputAction: TextInputAction.next,
              ),
            ),
            FormRow(
              title: l.agentKey,
              trailing: FormRowSecretTextField(
                controller: _key,
                hintText: l.optional,
                onFieldSubmitted: (_) => _save(),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
