# abap2graphify (prototype)

Builds a Graphify-compatible `graph.json` from ABAP source using the abaplint parser.
Deterministic, runs locally, no LLM and no network access at run time.

## Requirements
- Node.js 18+ and `npm install` (pulls `@abaplint/core`)
- ABAP source as files in abapGit layout (`*.clas.abap`, `*.prog.abap`, `*.fugr.*.abap`, `*.intf.abap`, plus the `.xml` files)
- Graphify (`uv tool install graphifyy`) for clustering and queries

## Usage
    node abap2graphify.js <repo-root> [--out <dir>] [--namespace "^(Z|Y)"]
    graphify cluster-only <repo-root> --no-label     # communities, GRAPH_REPORT.md, graph.html
    graphify path "ZBONDED_ANNUAL" "ZBONDED_RESULT"
    graphify explain "ZCL_BONDED_SETTLEMENT->RUN"

Do NOT run `graphify update` afterwards: it does not know ABAP and would rebuild the graph without these nodes.
Re-run abap2graphify instead (about 2 s for 45k lines).

## What is extracted
Nodes: program, include, class, interface, method, form, function group, function module,
plus placeholders (`metadata.external = true`) for tables, SAP-standard classes, function
modules, programs and transactions referenced but not present in the repo.

Edges (all tagged EXTRACTED unless noted):
| Relation | Source |
|---|---|
| method / contains | class->method, program->form, function group->function module |
| extends / implements | INHERITING FROM, INTERFACES, interface method implementations |
| calls | type-resolved method calls, PERFORM, CALL FUNCTION '<literal>', SUBMIT, CALL TRANSACTION |
| instantiates | NEW / CREATE OBJECT |
| references | other uses of a class or interface (types, static access, exceptions) |
| includes | INCLUDE |
| reads_from / writes_to | SELECT vs INSERT/UPDATE/MODIFY/DELETE on database tables |

PERFORM to a form defined in another program is matched by name and tagged INFERRED.

## Known limits
- Dynamic calls are skipped: CALL FUNCTION lv_name, CALL METHOD (name), SELECT FROM (tab).
- Method calls on objects whose type lives outside the repo resolve only to the class level.
- Function groups need the full abapGit file set (SAPL<group> main include and TOP include).
- Not covered yet: BAdI/enhancement implementations, CDS views, AMDP, events/handlers,
  authority checks, message classes, DDIC objects as first-class nodes.
- Tested on synthetic samples and abap2xlsx (105 files, 45k lines); not on a real customer codebase.
