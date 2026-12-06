# abap-graph-panel

Dependency graphs for ABAP code, in two forms:

| Folder | What it is | Runs where |
|---|---|---|
| `src/` | **ZABAP_GRAPH_PANEL** — an ABAP report that shows an object's dependency graph in a docking container inside SAP GUI | Inside SAP (S/4HANA, ABAP 7.55) |
| `abap2graphify/` | **abap2graphify** — a Node.js prototype that parses ABAP files with abaplint and writes a Graphify-compatible `graph.json` | Outside SAP, on abapGit-format files |

Both produce the same `graph.json` shape, so the output can be clustered and queried with
[Graphify](https://github.com/Graphify-Labs/graphify) (`graphify cluster-only`, `graphify path`, `graphify explain`).
Graphify itself has no ABAP parser, which is why these exist.

![ZABAP_GRAPH_PANEL preview](docs/preview.png)

## ZABAP_GRAPH_PANEL (v0.1)

**Status: not yet run on an SAP system.** The ABAP passes abaplint's parser and syntax check, and the
embedded graph page was tested in headless Chrome with sample data (`docs/preview.html`). The where-used
reads, docking and navigation still need a first test.

### Install
1. SE38: create report `ZABAP_GRAPH_PANEL` (type executable program).
2. Paste `src/zabap_graph_panel.prog.abap`, activate.

No screens, text elements, MIME objects or Z-tables are needed. The graph is drawn with plain
JavaScript and SVG embedded in the report, so nothing is loaded from the internet.

### Use
- Choose an object type (class, interface, program, function module, function group, table,
  transaction), enter the name and the number of hops, then **Show graph**.
- Options: **Uses** / **Used by** directions, **Z/Y objects only** (default on), **Max nodes** (150).
- Click a node to highlight its neighbours. Double-click to open it in the editor (new window).
  **Re-center here** rebuilds the graph around the selected node.
- **Download graph.json** saves a Graphify-compatible file.

### Data sources
It reads SAP's where-used index rather than parsing source:
`WBCROSSGT` (method calls, class usage), `CROSS` (function modules, SUBMIT, transactions),
`D010TAB` (table usage), `D010INC` (includes), `SEOMETAREL` (inheritance, interfaces),
`TFDIR` (function modules), `TSTC` (transactions).

### Known limits
- Nodes are objects, not methods. The methods involved are shown in the link tooltip.
- Table links mean "refers to": the index does not separate reads from writes, or SQL from type references.
- Table usage of a function module is only known per function group (marked INFERRED, drawn dashed).
- Not covered: PERFORM links, namespaced objects (`/XXX/`), BAdI implementations, dynamic calls.
- Results depend on the where-used index being up to date.

## abap2graphify

See [`abap2graphify/README.md`](abap2graphify/README.md). Tested on synthetic samples and on the
open-source abap2xlsx project (105 files, 45k lines, under 2 seconds).
