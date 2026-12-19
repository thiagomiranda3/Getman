// Assign exact HTTPS origins to a masked environment variable. The value
// never appears in this dialog. Saving removes it from the regular map.
import 'package:getman/core/domain/entities/restricted_secret.dart';
import 'package:getman/core/theme/app_theme.dart';
import 'package:getman/core/ui/material.dart';
import 'package:getman/core/ui/widgets/confirm_dialog.dart';
import 'package:getman/core/ui/widgets/responsive_dialog.dart';
import 'package:getman/features/environments/domain/entities/environment_entity.dart';
import 'package:getman/l10n/l10n.dart';

Future<EnvironmentEntity?> editDestinations(
  BuildContext context,
  EnvironmentEntity env,
) => showResponsiveDialog<EnvironmentEntity>(
  context,
  builder: (_) => _Destinations(env),
);

class _Destinations extends StatefulWidget {
  const new(this.env);
  final EnvironmentEntity env;
  @override
  State<_Destinations> createState() => _DestinationsState();
}

class _DestinationsState extends State<_Destinations> {
  late final Set<String> names = {
    ...widget.env.restricted.keys,
    ...widget.env.secretKeys,
  };
  late String selected = names.first;
  late final origins = TextEditingController(text: current);
  String get current =>
      widget.env.restricted[selected]?.destinations.join(', ') ?? '';
  bool invalid = false;

  @override
  void dispose() {
    origins.dispose();
    super.dispose();
  }

  void save({bool release = false}) {
    final env = widget.env;
    final entries = {...env.restricted};
    final values = {...env.variables};
    final flags = {...env.secretKeys};
    if (release) {
      values[selected] = entries.remove(selected)!.value;
      flags.add(selected);
    } else {
      try {
        entries[selected] = RestrictedSecret(
          value: entries[selected]?.value ?? values.remove(selected) ?? '',
          destinations: origins.text.split(','),
        );
        flags.remove(selected);
      } on FormatException {
        setState(() => invalid = true);
        return;
      }
    }
    Navigator.of(context).pop(
      env.copyWith(variables: values, secretKeys: flags, restricted: entries),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = context.l10n;
    final gap = SizedBox(height: context.appLayout.tabSpacing);
    return ResponsiveDialogScaffold(
      title: Text(s.secretDestinations),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s.destinationHelp),
            gap,
            Wrap(
              spacing: context.appLayout.tabSpacing,
              children: [
                for (final name in names)
                  ChoiceChip(
                    selected: name == selected,
                    label: Text(name, overflow: TextOverflow.ellipsis),
                    avatar: widget.env.restricted.containsKey(name)
                        ? const Icon(Icons.shield)
                        : null,
                    onSelected: (_) => setState(() {
                      selected = name;
                      origins.text = current;
                      invalid = false;
                    }),
                  ),
              ],
            ),
            gap,
            TextField(
              key: const ValueKey('secret_origins'),
              controller: origins,
              autocorrect: false,
              decoration: InputDecoration(
                labelText: s.allowedOrigins,
                hintText: 'https://api.example.com:8443',
              ),
            ),
            if (invalid)
              Text(
                s.invalidDestination,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (widget.env.restricted.containsKey(selected))
              TextButton(
                onPressed: () => ConfirmDialog.show(
                  context,
                  title: s.releaseSecret,
                  message: s.releaseSecretHint,
                  confirmLabel: s.releaseSecret,
                  onConfirm: () => save(release: true),
                ),
                child: Text(s.releaseSecret),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(s.cancel),
        ),
        FilledButton(onPressed: save, child: Text(s.save)),
      ],
    );
  }
}
