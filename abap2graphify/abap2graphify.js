#!/usr/bin/env node
/*
 * abap2graphify — build a Graphify-compatible graph.json from ABAP source
 * (abapGit file layout) using the abaplint parser. No LLM involved.
 *
 * Usage: node abap2graphify.js <repo-root> [--out <dir>] [--namespace "^(Z|Y)"]
 * Then:  graphify cluster-only <repo-root>      (communities, report, graph.html)
 */
const a = require("@abaplint/core");
const fs = require("fs");
const path = require("path");

// ---------- CLI ----------
const args = process.argv.slice(2);
if (!args[0] || args[0].startsWith("--")) {
  console.error('Usage: abap2graphify <repo-root> [--out <dir>] [--namespace "^(Z|Y)"]');
  process.exit(2);
}
const root = path.resolve(args[0]);
const opt = (name, dflt) => { const i = args.indexOf(name); return i > 0 ? args[i + 1] : dflt; };
const outDir = path.resolve(opt("--out", path.join(root, "graphify-out")));
const namespace = opt("--namespace", "^(Z|Y|LZ|LY|/)");

// ---------- load files ----------
const SKIP_DIRS = new Set([".git", "node_modules", "graphify-out"]);
function* walk(dir) {
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    if (e.isDirectory()) { if (!SKIP_DIRS.has(e.name)) yield* walk(path.join(dir, e.name)); }
    else if (/\.(abap|xml)$/i.test(e.name)) yield path.join(dir, e.name);
  }
}
const conf = a.Config.getDefault().get();
conf.syntax.errorNamespace = namespace;
conf.syntax.version = "v755"; // S/4HANA 2021
const reg = new a.Registry(new a.Config(JSON.stringify(conf)));
const relOf = new Map(); // abaplint filename -> repo-relative path
let fileCount = 0;
for (const f of walk(root)) {
  const rel = path.relative(root, f).split(path.sep).join("/");
  reg.addFile(new a.MemoryFile(rel, fs.readFileSync(f, "utf8")));
  relOf.set(rel, rel);
  if (/\.abap$/i.test(f)) fileCount++;
}
reg.parse();

// ---------- graph builders ----------
const nodes = new Map();
const edges = new Map();
const slug = (s) => s.toLowerCase().replace(/[^a-z0-9_]+/g, "_").replace(/^_+|_+$/g, "");
const nid = (kind, ...parts) => "abap_" + kind + "_" + parts.map(slug).join("_");

function addNode(id, label, kind, sourceFile, line, extra = {}) {
  const prev = nodes.get(id);
  // a real definition always wins over an external placeholder
  if (prev && !(prev.metadata.external && !extra.external)) return id;
  nodes.set(id, {
    id, label, _origin: "ast", file_type: "code",
    metadata: { language: "abap", kind, ...extra },
    norm_label: label.toLowerCase(),
    source_file: sourceFile || "",
    source_location: line ? "L" + line : "",
    ...(["method", "form", "function", "program"].includes(kind) ? { _callable: true } : {}),
  });
  return id;
}
function addEdge(source, target, relation, sourceFile, line, confidence = "EXTRACTED") {
  if (!source || !target || source === target) return;
  const key = source + "|" + relation + "|" + target;
  const prev = edges.get(key);
  if (prev) { prev.weight += 1; return; }
  edges.set(key, {
    source, target, relation, _origin: "ast", confidence,
    confidence_score: confidence === "EXTRACTED" ? 1.0 : 0.7,
    source_file: sourceFile || "", source_location: line ? "L" + line : "", weight: 1.0,
  });
}
// placeholder for something referenced but not present in the repo (SAP standard, other packages)
const external = (kind, name) => addNode(nid(kind, name), name.toUpperCase(), kind, "", 0, { external: true });

const ID = {
  clas: (n) => nid("clas", n), intf: (n) => nid("intf", n), prog: (n) => nid("prog", n),
  fugr: (n) => nid("fugr", n), func: (n) => nid("func", n), tabl: (n) => nid("tabl", n),
  method: (cls, m) => nid("meth", cls, m), form: (prog, f) => nid("form", prog, f),
};
const ooId = (name) => {
  const n = name.toUpperCase();
  if (nodes.has(ID.clas(n))) return ID.clas(n);
  if (nodes.has(ID.intf(n))) return ID.intf(n);
  return external("class", n);
};

// ---------- pass 1: definitions ----------
const abapObjects = [...reg.getObjects()].filter((o) => o instanceof a.ABAPObject);
const ownerOfForm = new Map(); // FORM name -> program node id (first definition)

for (const obj of abapObjects) {
  const oname = obj.getName(), otype = obj.getType();
  for (const file of obj.getABAPFiles()) {
    const src = relOf.get(file.getFilename()) || file.getFilename();
    const info = file.getInfo();

    if (otype === "PROG") addNode(ID.prog(oname), oname, obj.isInclude?.() ? "include" : "program", src, 1);
    if (otype === "FUGR") addNode(ID.fugr(oname), oname, "function_group", src, 1);

    for (const c of info.listClassDefinitions()) {
      const cid = addNode(ID.clas(c.name), c.name.toUpperCase(), "class", src, c.identifier.getStart().getRow(),
        { abstract: c.isAbstract, final: c.isFinal, for_testing: c.isForTesting });
      for (const m of c.methods)
        addEdge(cid, addNode(ID.method(c.name, m.name), `${c.name.toUpperCase()}->${m.name.toUpperCase()}`, "method",
          src, m.identifier.getStart().getRow(), { visibility: String(m.visibility) }), "method", src);
    }
    for (const i of info.listInterfaceDefinitions()) {
      const iid = addNode(ID.intf(i.name), i.name.toUpperCase(), "interface", src, i.identifier.getStart().getRow());
      for (const m of i.methods)
        addEdge(iid, addNode(ID.method(i.name, m.name), `${i.name.toUpperCase()}->${m.name.toUpperCase()}`, "method",
          src, m.identifier.getStart().getRow()), "method", src);
    }
    for (const f of info.listFormDefinitions()) {
      const owner = otype === "FUGR" ? ID.fugr(oname) : ID.prog(oname);
      const fid = addNode(ID.form(oname, f.name), `${oname}:${f.name.toUpperCase()}`, "form", src, f.identifier.getStart().getRow());
      addEdge(owner, fid, "contains", src);
      if (!ownerOfForm.has(f.name.toUpperCase())) ownerOfForm.set(f.name.toUpperCase(), fid);
    }
    for (const st of file.getStatements()) {
      if (st.get() instanceof a.Statements.FunctionModule) {
        const fn = st.findFirstExpression(a.Expressions.Field)?.concatTokens();
        if (fn) addEdge(ID.fugr(oname), addNode(ID.func(fn), fn.toUpperCase(), "function", src, st.getStart().getRow()), "contains", src);
      }
    }
  }
}

// ---------- pass 2: relationships ----------
const S = a.Statements, E = a.Expressions;
const stripQuotes = (s) => s.replace(/^['`]|['`]$/g, "");
let syntaxIssues = 0;

for (const obj of abapObjects) {
  const oname = obj.getName(), otype = obj.getType();
  const objNode = otype === "CLAS" ? ID.clas(oname) : otype === "INTF" ? ID.intf(oname)
    : otype === "FUGR" ? ID.fugr(oname) : ID.prog(oname);
  if (!nodes.has(objNode)) continue;

  // 2a. inheritance / interface implementation (from definitions)
  for (const file of obj.getABAPFiles()) {
    const src = relOf.get(file.getFilename()) || file.getFilename();
    for (const c of file.getInfo().listClassDefinitions()) {
      if (c.superClassName) addEdge(ID.clas(c.name), ooId(c.superClassName), "extends", src);
      for (const i of c.interfaces) addEdge(ID.clas(c.name), ooId(i.name), "implements", src);
    }
    for (const i of file.getInfo().listInterfaceDefinitions())
      for (const sub of i.interfaces) addEdge(ID.intf(i.name), ooId(sub.name), "extends", src);
  }

  // 2b. statement walk: function calls, PERFORM, SUBMIT, INCLUDE, database access
  for (const file of obj.getABAPFiles()) {
    const src = relOf.get(file.getFilename()) || file.getFilename();
    let cls = null, scope = objNode;
    for (const st of file.getStatements()) {
      const t = st.get(), line = st.getStart().getRow();
      if (t instanceof S.ClassImplementation) cls = st.findFirstExpression(E.ClassName)?.concatTokens();
      else if (t instanceof S.EndClass) { cls = null; scope = objNode; }
      else if (t instanceof S.MethodImplementation && cls) {
        const raw = st.findFirstExpression(E.MethodName)?.concatTokens() || "";
        const [owner, m] = raw.includes("~") ? raw.split("~") : [cls, raw];
        scope = addNode(ID.method(cls, raw), `${cls.toUpperCase()}->${raw.toUpperCase()}`, "method", src, line);
        addEdge(ID.clas(cls), scope, "method", src);
        if (owner !== cls) addEdge(scope, addNode(ID.method(owner, m), `${owner.toUpperCase()}->${m.toUpperCase()}`, "method", "", 0, { external: true }), "implements", src, line);
      } else if (t instanceof S.EndMethod) scope = cls ? ID.clas(cls) : objNode;
      else if (t instanceof S.Form) scope = ID.form(oname, st.findFirstExpression(E.FormName)?.concatTokens() || "");
      else if (t instanceof S.EndForm) scope = objNode;
      else if (t instanceof S.FunctionModule) scope = ID.func(st.findFirstExpression(E.Field)?.concatTokens() || "");
      else if (t instanceof S.EndFunction) scope = objNode;
      else if (t instanceof S.CallFunction) {
        const fn = st.findFirstExpression(E.FunctionName)?.concatTokens();
        if (fn && /^['`]/.test(fn)) { // literal name only; dynamic names are not resolvable statically
          const name = stripQuotes(fn);
          addEdge(scope, nodes.has(ID.func(name)) ? ID.func(name) : external("function", name), "calls", src, line);
        }
      } else if (t instanceof S.Perform) {
        const fn = st.findFirstExpression(E.FormName)?.concatTokens();
        if (fn) {
          const local = ID.form(oname, fn);
          const target = nodes.has(local) ? local : ownerOfForm.get(fn.toUpperCase());
          if (target) addEdge(scope, target, "calls", src, line, nodes.has(local) ? "EXTRACTED" : "INFERRED");
        }
      } else if (t instanceof S.Submit) {
        const p = st.findFirstExpression(E.IncludeName)?.concatTokens();
        if (p) addEdge(scope, nodes.has(ID.prog(p)) ? ID.prog(p) : external("program", p), "calls", src, line);
      } else if (t instanceof S.Include) {
        const p = st.findFirstExpression(E.IncludeName)?.concatTokens();
        if (p) addEdge(scope, nodes.has(ID.prog(p)) ? ID.prog(p) : external("include", p), "includes", src, line);
      } else if (t instanceof S.CallTransaction) {
        const tc = st.findFirstExpression(E.Constant)?.concatTokens();
        if (tc) addEdge(scope, external("transaction", stripQuotes(tc)), "calls", src, line);
      } else {
        const write = t instanceof S.ModifyDatabase || t instanceof S.InsertDatabase
          || t instanceof S.UpdateDatabase || t instanceof S.DeleteDatabase;
        const read = t instanceof S.Select || t instanceof S.SelectLoop || t instanceof S.With || t instanceof S.OpenCursor;
        if (write || read || st.findFirstExpression(E.Select)) {
          const tabs = new Set(st.findAllExpressions(E.DatabaseTable).map((x) => x.concatTokens()));
          for (const tb of tabs) {
            if (/^[(@]/.test(tb)) continue; // dynamic table name
            addEdge(scope, addNode(ID.tabl(tb), tb.toUpperCase(), "table", "", 0, { external: true }),
              write ? "writes_to" : "reads_from", src, line);
          }
        }
      }
    }
  }

  // 2c. type-resolved OO references from abaplint's syntax analysis
  let spaghetti;
  try {
    const res = new a.SyntaxLogic(reg, obj).run();
    syntaxIssues += res.issues.length;
    spaghetti = res.spaghetti;
  } catch (e) { console.error(`  syntax analysis failed for ${otype} ${oname}: ${e.message}`); continue; }

  const visit = (n, scope, cls) => {
    const { stype, sname } = n.getIdentifier();
    const src = relOf.get(n.getIdentifier().filename) || n.getIdentifier().filename;
    if (stype === "class_implementation" || stype === "class_definition") { cls = sname; scope = ID.clas(sname); }
    else if (stype === "interface") scope = ID.intf(sname);
    else if (stype === "method" && cls) scope = ID.method(cls, sname);
    else if (stype === "form") scope = ID.form(oname, sname);
    else if (stype === "function") scope = ID.func(sname);
    if (!nodes.has(scope)) scope = objNode;

    for (const r of n.getData().references) {
      const line = r.position.getStart().getRow();
      const oo = r.extra?.ooName;
      if (r.referenceType === a.ReferenceType.MethodReference && oo && r.resolved) {
        const target = ID.method(oo, r.resolved.getName());
        if (!nodes.has(target)) { // SAP standard / other package
          addNode(target, `${oo.toUpperCase()}->${r.resolved.getName().toUpperCase()}`, "method", "", 0, { external: true });
          addEdge(ooId(oo), target, "method", "");
        }
        addEdge(scope, target, "calls", src, line);
      } else if (r.referenceType === a.ReferenceType.ConstructorReference && oo) {
        addEdge(scope, ooId(oo), "instantiates", src, line);
      } else if (r.referenceType === a.ReferenceType.ObjectOrientedReference && oo
                 && stype !== "class_definition" && stype !== "interface") {
        addEdge(scope, ooId(oo), "references", src, line);
      } else if (r.referenceType === a.ReferenceType.ObjectOrientedVoidReference && oo) {
        addEdge(scope, ooId(oo), "references", src, line); // class outside the repo (e.g. CL_*)
      }
    }
    for (const c of n.getChildren()) visit(c, scope, cls);
  };
  visit(spaghetti.getTop(), objNode, null);
}

// ---------- write ----------
const graph = {
  directed: false, multigraph: false,
  graph: { schema_version: 1, generator: "abap2graphify 0.1 (abaplint " + require("@abaplint/core/package.json").version + ")" },
  nodes: [...nodes.values()], links: [...edges.values()], hyperedges: [],
};
fs.mkdirSync(outDir, { recursive: true });
fs.writeFileSync(path.join(outDir, "graph.json"), JSON.stringify(graph, null, 1));

const count = (arr, key) => arr.reduce((m, x) => (m[key(x)] = (m[key(x)] || 0) + 1, m), {});
console.log(`abap2graphify: ${fileCount} ABAP files, ${abapObjects.length} objects`);
console.log(`  nodes ${graph.nodes.length}:`, count(graph.nodes, (n) => n.metadata.kind + (n.metadata.external ? "(ext)" : "")));
console.log(`  edges ${graph.links.length}:`, count(graph.links, (e) => e.relation));
console.log(`  abaplint syntax issues (unresolved references): ${syntaxIssues}`);
console.log(`  wrote ${path.join(outDir, "graph.json")}`);
