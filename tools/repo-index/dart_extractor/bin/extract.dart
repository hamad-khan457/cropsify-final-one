// Dart facts extractor for the repo graph.
//
// Parses Dart files with package:analyzer (parsed/unresolved AST -- fast and
// incremental; full resolution is deliberately skipped because this index is a
// navigation layer, not a source of truth) and emits language-neutral facts
// consumed by tools/repo-index/repograph.py.
//
// Usage:
//   dart run bin/extract.dart --root <componentRoot> --out <file.json> <relPath>...
import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/features.dart';
import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';

/// Superclasses that tell us what role a class plays in a Flutter app.
const _widgetBases = {'StatelessWidget', 'StatefulWidget', 'CustomPainter'};

/// Method names that signal a Provider/state read at a call site.
const _stateReaders = {'watch', 'read', 'select'};

/// Constructors that wrap a destination screen in a route.
const _navWrappers = {
  'MaterialPageRoute',
  'CupertinoPageRoute',
  'PageRouteBuilder',
};

/// Functions that open a new surface, taking the destination as a builder.
const _navFunctions = {'showModalBottomSheet', 'showDialog', 'showBottomSheet'};

/// Call targets that indicate an outbound network/API call. None exist in the
/// Flutter app yet; this keeps the extractor ready for the backend work.
const _apiReceivers = {'http', 'dio', 'Dio', 'HttpClient', 'Client', 'ApiClient'};

void main(List<String> args) {
  String? root;
  String? out;
  final files = <String>[];
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--root') {
      root = args[++i];
    } else if (args[i] == '--out') {
      out = args[++i];
    } else {
      files.add(args[i]);
    }
  }
  if (root == null || out == null) {
    stderr.writeln('usage: extract.dart --root <dir> --out <file> <relPath>...');
    exit(2);
  }

  final outFiles = <dynamic>[];
  final outErrors = <dynamic>[];
  for (final rel in files) {
    final abs = '$root/$rel'.replaceAll('/', Platform.pathSeparator);
    try {
      outFiles.add(_extractFile(abs, rel));
    } catch (e) {
      outErrors.add({'path': rel, 'error': e.toString()});
    }
  }
  File(out).writeAsStringSync(jsonEncode({'files': outFiles, 'errors': outErrors}));
  stdout.writeln('extracted=${outFiles.length} errors=${outErrors.length}');
}

Map<String, dynamic> _extractFile(String abs, String rel) {
  final parsed =
      parseFile(path: abs, featureSet: FeatureSet.latestLanguageVersion());
  final unit = parsed.unit;
  final lineInfo = parsed.lineInfo;
  int lineOf(int offset) => lineInfo.getLocation(offset).lineNumber;

  final imports = <Map<String, dynamic>>[];
  for (final d in unit.directives) {
    String? uri;
    String kind;
    if (d is ImportDirective) {
      uri = d.uri.stringValue;
      kind = 'import';
    } else if (d is ExportDirective) {
      uri = d.uri.stringValue;
      kind = 'export';
    } else if (d is PartDirective) {
      uri = d.uri.stringValue;
      kind = 'part';
    } else {
      continue;
    }
    if (uri == null) continue;
    imports.add({'uri': uri, 'kind': kind, 'line': lineOf(d.offset)});
  }

  final symbols = <Map<String, dynamic>>[];
  void addSymbol(String name, String kind, int offset, int endOffset,
      {String? superName, String? parent}) {
    symbols.add({
      'name': name,
      'kind': kind,
      'line': lineOf(offset),
      'end_line': lineOf(endOffset),
      'super': superName,
      'parent': parent,
      'exported': !name.startsWith('_'),
    });
  }

  String bare(String s) => s.split('<').first.replaceAll('?', '').trim();

  for (final decl in unit.declarations) {
    if (decl is ClassDeclaration) {
      final superSrc = decl.extendsClause?.superclass.toSource();
      final base = superSrc == null ? null : bare(superSrc);
      final withSrc = decl.withClause?.toSource() ?? '';
      var kind = 'class';
      if (base != null && _widgetBases.contains(base)) {
        kind = base == 'StatelessWidget'
            ? 'stateless_widget'
            : base == 'StatefulWidget'
                ? 'stateful_widget'
                : 'painter';
      } else if (base != null && base == 'State') {
        kind = 'widget_state';
      } else if ((superSrc ?? '').contains('ChangeNotifier') ||
          withSrc.contains('ChangeNotifier')) {
        kind = 'change_notifier';
      }
      addSymbol(decl.name.lexeme, kind, decl.offset, decl.end,
          superName: superSrc);
      for (final m in decl.members) {
        if (m is MethodDeclaration) {
          addSymbol(
              m.name.lexeme,
              m.isGetter
                  ? 'getter'
                  : m.isSetter
                      ? 'setter'
                      : 'method',
              m.offset,
              m.end,
              parent: decl.name.lexeme);
        } else if (m is FieldDeclaration) {
          for (final v in m.fields.variables) {
            addSymbol(v.name.lexeme, 'field', v.offset, v.end,
                parent: decl.name.lexeme);
          }
        }
      }
    } else if (decl is EnumDeclaration) {
      addSymbol(decl.name.lexeme, 'enum', decl.offset, decl.end);
      for (final c in decl.constants) {
        addSymbol(c.name.lexeme, 'enum_value', c.offset, c.end,
            parent: decl.name.lexeme);
      }
    } else if (decl is MixinDeclaration) {
      addSymbol(decl.name.lexeme, 'mixin', decl.offset, decl.end);
    } else if (decl is ExtensionDeclaration) {
      addSymbol(decl.name?.lexeme ?? '(unnamed extension)', 'extension',
          decl.offset, decl.end);
    } else if (decl is FunctionDeclaration) {
      addSymbol(decl.name.lexeme, 'function', decl.offset, decl.end);
    } else if (decl is TypeAlias) {
      addSymbol(decl.name.lexeme, 'typedef', decl.offset, decl.end);
    } else if (decl is TopLevelVariableDeclaration) {
      for (final v in decl.variables.variables) {
        addSymbol(v.name.lexeme, 'variable', v.offset, v.end);
      }
    }
  }

  final visitor = _FactsVisitor(lineOf);
  unit.accept(visitor);

  return {
    'path': rel,
    'imports': imports,
    'symbols': symbols,
    'refs': visitor.refs.values.toList(),
    'edges': visitor.edges,
    'parse_errors': parsed.errors.length,
  };
}

/// Collects references and semantic edges (navigation, state, API) in one pass.
class _FactsVisitor extends RecursiveAstVisitor<void> {
  _FactsVisitor(this.lineOf);

  final int Function(int) lineOf;

  /// Deduped by name|kind|line so repeated identifiers do not bloat the index.
  final Map<String, Map<String, dynamic>> refs = {};
  final List<Map<String, dynamic>> edges = [];

  String _bare(String s) => s.split('<').first.replaceAll('?', '').trim();

  void _ref(String name, String kind, int offset) {
    if (name.isEmpty) return;
    final line = lineOf(offset);
    refs['$name|$kind|$line'] = {'name': name, 'kind': kind, 'line': line};
  }

  void _edge(String kind, String target, int offset, {String? detail}) {
    if (target.isEmpty) return;
    edges.add({
      'kind': kind,
      'target': target,
      'line': lineOf(offset),
      'detail': detail,
    });
  }

  /// Constructor names created anywhere inside [node] -- used to find the
  /// destination widget nested in a route/builder argument.
  List<String> _nestedConstructions(AstNode node) {
    final finder = _ConstructionFinder();
    node.accept(finder);
    return finder.names;
  }

  /// Handles a widget construction regardless of how the parser modelled it.
  /// See [constructedTypeOf] for why both node types must be covered.
  void _handleConstruction(AstNode node, String type, ArgumentList arguments,
      TypeArgumentList? typeArguments) {
    _ref(type, 'construct', node.offset);

    if (_navWrappers.contains(type)) {
      for (final dest in _nestedConstructions(arguments)) {
        _edge('navigates_to', dest, node.offset, detail: type);
      }
    }
    if (type.startsWith('ChangeNotifierProvider') ||
        type == 'Provider' ||
        type == 'MultiProvider') {
      for (final dest in _nestedConstructions(arguments)) {
        _edge('provides_state', dest, node.offset, detail: type);
      }
    }
    if (type == 'Consumer' || type == 'Selector') {
      final ta = typeArguments?.arguments;
      if (ta != null && ta.isNotEmpty) {
        _edge('consumes_state', _bare(ta.first.toSource()), node.offset,
            detail: type);
      }
    }
  }

  @override
  void visitNamedType(NamedType node) {
    _ref(_bare(node.toSource()), 'type', node.offset);
    super.visitNamedType(node);
  }

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    _handleConstruction(node, _bare(node.constructorName.type.toSource()),
        node.argumentList, node.constructorName.type.typeArguments);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final name = node.methodName.name;
    final target = node.target?.toSource() ?? '';
    _ref(name, 'call', node.offset);

    // Unresolved AST models `Foo(...)` as a method invocation, so a widget
    // construction without `const`/`new` arrives here rather than above.
    final asType = constructedTypeOf(node);
    if (asType != null) {
      _handleConstruction(node, asType, node.argumentList, node.typeArguments);
    }

    // context.watch<AppState>() / context.read<T>() / Provider.of<T>(context)
    final typeArgs = node.typeArguments?.arguments;
    if (typeArgs != null && typeArgs.isNotEmpty) {
      final t = _bare(typeArgs.first.toSource());
      if (_stateReaders.contains(name) || (target == 'Provider' && name == 'of')) {
        _edge('consumes_state', t, node.offset, detail: '$target.$name');

        // Capture the member touched right after the read, e.g.
        // context.read<AppState>().approveTask(...) -> AppState.approveTask
        final parent = node.parent;
        if (parent is MethodInvocation && parent.target == node) {
          _edge('uses_state_member', '$t.${parent.methodName.name}',
              parent.offset, detail: 'method');
        } else if (parent is PropertyAccess && parent.target == node) {
          _edge('uses_state_member', '$t.${parent.propertyName.name}',
              parent.offset, detail: 'property');
        }
      }
    }

    // Surfaces opened via a builder function rather than a route object.
    if (_navFunctions.contains(name)) {
      for (final dest in _nestedConstructions(node.argumentList)) {
        _edge('navigates_to', dest, node.offset, detail: name);
      }
    }

    // Outbound API calls (future backend integration).
    if (_apiReceivers.contains(_bare(target)) &&
        const {'get', 'post', 'put', 'patch', 'delete', 'head', 'request'}
            .contains(name.toLowerCase())) {
      final arg = node.argumentList.arguments.isEmpty
          ? ''
          : node.argumentList.arguments.first.toSource();
      _edge('calls_api', '${name.toUpperCase()} $arg', node.offset,
          detail: target);
    }

    super.visitMethodInvocation(node);
  }
}

/// The type name a node constructs, or null if it is not a construction.
///
/// Without resolution the parser cannot tell `Foo()` (a constructor call) from
/// `foo()` (a function call), so it models both as a [MethodInvocation]; only
/// `const Foo()` / `new Foo()` become an [InstanceCreationExpression]. Dart's
/// UpperCamelCase type convention makes an untargeted capitalised callee a
/// reliable stand-in for a construction.
String? constructedTypeOf(AstNode node) {
  if (node is InstanceCreationExpression) {
    return node.constructorName.type.toSource().split('<').first.trim();
  }
  if (node is MethodInvocation && node.target == null) {
    final name = node.methodName.name;
    if (name.isNotEmpty && RegExp(r'^[A-Z]').hasMatch(name)) return name;
  }
  return null;
}

/// Collects the names of every widget constructed within a subtree.
class _ConstructionFinder extends RecursiveAstVisitor<void> {
  final List<String> names = [];

  @override
  void visitInstanceCreationExpression(InstanceCreationExpression node) {
    final t = constructedTypeOf(node);
    if (t != null) names.add(t);
    super.visitInstanceCreationExpression(node);
  }

  @override
  void visitMethodInvocation(MethodInvocation node) {
    final t = constructedTypeOf(node);
    if (t != null) names.add(t);
    super.visitMethodInvocation(node);
  }
}
