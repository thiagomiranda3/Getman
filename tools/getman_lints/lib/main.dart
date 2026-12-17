// Dart analysis server entry point for Getman's architecture rules.
import 'package:analysis_server_plugin/plugin.dart';
import 'package:analysis_server_plugin/registry.dart';
import 'package:getman_lints/getman_lints.dart';

final plugin = _GetmanPlugin();

class _GetmanPlugin extends Plugin {
  @override
  String get name => 'getman_lints';

  @override
  void register(PluginRegistry registry) {
    registry
      ..registerWarningRule(AvoidGetItInWidgets())
      ..registerWarningRule(AvoidHardcodedBrandColors())
      ..registerWarningRule(BlocDependsOnAbstractions())
      ..registerWarningRule(PlatformIoOutsideIoFiles())
      ..registerWarningRule(EquatablePropsComplete())
      ..registerWarningRule(DomainNoInfrastructureImports())
      ..registerWarningRule(FileHeaderRequired());
  }
}
