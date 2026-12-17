const CompilerToken = Object.freeze({
  source: 'design.ts',
  lib: 'lib.es5.d.ts',
  empty: '',
  newline: '\n',
  line: 'Line ',
  code: ' · TS',
  separator: ' · ',
  space: ' ',
  slider: 'slider',
  bindings: 'physical.d.ts',
  unit: '__unit',
  missingUnit: 'Slider needs one dimensional quantity',
  bar: 'bar',
  megaPascal: 'MPa',
  emitSlider: '__slider',
  assembly: 'assembly',
  emitAssembly: '__assembly',
  emptyOutput: 'No TypeScript output',
})

// Only the TypeScript compiler sees this context. No guest JavaScript executes here.
function createCompiler(files) {
  const options = { target: ts.ScriptTarget.ES2020, strict: true, noLib: true,
    module: ts.ModuleKind.None, noResolve: true, skipLibCheck: true, types: [] }
  const libs = Object.keys(files)
  const parsed = Object.create(null)
  for (const name of libs) parsed[name] = ts.createSourceFile(name, files[name], options.target, true)
  const name = CompilerToken.source
  let js
  const host = {
    getSourceFile: f => parsed[f], getDefaultLibFileName: () => CompilerToken.lib,
    writeFile: (_, s) => { js = s }, getCurrentDirectory: () => CompilerToken.empty,
    getDirectories: () => [], fileExists: f => !!parsed[f], readFile: f => parsed[f]?.text,
    getCanonicalFileName: f => f, useCaseSensitiveFileNames: () => true, getNewLine: () => CompilerToken.newline
  }
  return source => {
    js = undefined
    const file = parsed[name] = ts.createSourceFile(name, source, options.target, true)
    const program = ts.createProgram([...libs, name], options, host)
    const diagnostic = program.getSyntacticDiagnostics(file)[0] || program.getSemanticDiagnostics(file)[0]
    if (diagnostic) {
      const p = file.getLineAndCharacterOfPosition(diagnostic.start || 0)
      throw Error(CompilerToken.line + (p.line+1) + CompilerToken.code + diagnostic.code + CompilerToken.separator +
                  ts.flattenDiagnosticMessageText(diagnostic.messageText, CompilerToken.space))
    }
    // Retain source locations even when TypeScript removes types or transforms enums.
    const locate = context => {
      function visit(node) {
        if (ts.isCallExpression(node) && ts.isIdentifier(node.expression) &&
            node.expression.text === CompilerToken.slider && node.arguments.length === 1) {
          const check = program.getTypeChecker()
          const symbol = check.getSymbolAtLocation(node.expression)
          if (symbol?.declarations?.some(d => d.getSourceFile().fileName === CompilerToken.bindings)) {
            const arg = node.arguments[0]
            const unit = check.getTypeAtLocation(arg).getProperty(CompilerToken.unit)
            const dim = unit && check.getTypeOfSymbolAtLocation(unit,arg).value
            if (!dim) throw Error(CompilerToken.missingUnit)
            const row = file.getLineAndCharacterOfPosition(node.getStart(file)).line
            let binding = node
            while (ts.isPropertyAccessExpression(binding.parent) &&
                   ts.isCallExpression(binding.parent.parent) &&
                   binding.parent.parent.expression === binding.parent) {
              binding = binding.parent.parent
            }
            const displayUnit = dim === CompilerToken.bar && ts.isCallExpression(arg) &&
              ts.isIdentifier(arg.expression) && arg.expression.text === CompilerToken.megaPascal ? CompilerToken.megaPascal : dim
            const key = ts.isVariableDeclaration(binding.parent) ? binding.parent.name.getText(file) : CompilerToken.empty
            const f = context.factory
            return f.createCallExpression(f.createIdentifier(CompilerToken.emitSlider), undefined, [
              arg, f.createStringLiteral(displayUnit), f.createStringLiteral(key),
              ...[row,arg.getStart(file),arg.getEnd()].map(n=>f.createNumericLiteral(n))
            ])
          }
        }
        if (ts.isCallExpression(node) && ts.isIdentifier(node.expression) &&
            node.expression.text === CompilerToken.assembly &&
            program.getTypeChecker().getSymbolAtLocation(node.expression)?.declarations?.some(
              d => d.getSourceFile().fileName === CompilerToken.bindings)) {
          const row = file.getLineAndCharacterOfPosition(node.getStart(file)).line
          return context.factory.createCallExpression(context.factory.createIdentifier(CompilerToken.emitAssembly),undefined,
            [context.factory.createNumericLiteral(row), ...node.arguments.map(a => ts.visitNode(a,visit))])
        }
        return ts.visitEachChild(node, visit, context)
      }
      return root => ts.visitNode(root, visit)
    }
    program.emit(file, undefined, undefined, false, { before: [locate] })
    if (!js) throw Error(CompilerToken.emptyOutput)
    return js
  }
}
