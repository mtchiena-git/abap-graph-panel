*&---------------------------------------------------------------------*
*& Report ZABAP_GRAPH_PANEL                                    v0.1
*&---------------------------------------------------------------------*
*& Dependency graph of an ABAP object, shown in a docking container.
*&  - Reads SAP's where-used index (WBCROSSGT, CROSS, D010TAB, D010INC,
*&    SEOMETAREL, TFDIR, TSTC). No source parsing, no external calls.
*&  - Click a node: highlight neighbours. Double-click: open in editor.
*&    "Re-center here": rebuild the graph around the selected node.
*&  - "Download graph.json": Graphify-compatible file for AI agents.
*& Self-contained: no screens, text elements, MIME objects or Z-tables.
*&---------------------------------------------------------------------*
REPORT zabap_graph_panel.

TABLES sscrfields.

TYPES: ty_type TYPE c LENGTH 4,      " CLAS INTF PROG FUGR FUNC TABL TRAN
       ty_name TYPE c LENGTH 40.

*----------------------------------------------------------------------*
* Selection screen (texts are set in INITIALIZATION)
*----------------------------------------------------------------------*
SELECTION-SCREEN BEGIN OF LINE.
  SELECTION-SCREEN COMMENT 1(12) c_type FOR FIELD p_type.
  SELECTION-SCREEN POSITION 14.
  PARAMETERS p_type TYPE ty_type AS LISTBOX VISIBLE LENGTH 18 DEFAULT 'CLAS' OBLIGATORY.
  SELECTION-SCREEN COMMENT 37(5) c_name FOR FIELD p_name.
  SELECTION-SCREEN POSITION 43.
  PARAMETERS p_name TYPE ty_name VISIBLE LENGTH 30.
  SELECTION-SCREEN COMMENT 75(5) c_hops FOR FIELD p_hops.
  SELECTION-SCREEN POSITION 81.
  PARAMETERS p_hops TYPE n LENGTH 1 DEFAULT '1'.
SELECTION-SCREEN END OF LINE.
SELECTION-SCREEN BEGIN OF LINE.
  PARAMETERS p_uses AS CHECKBOX DEFAULT 'X'.
  SELECTION-SCREEN COMMENT 3(8) c_uses FOR FIELD p_uses.
  SELECTION-SCREEN POSITION 13.
  PARAMETERS p_used AS CHECKBOX DEFAULT 'X'.
  SELECTION-SCREEN COMMENT 15(8) c_used FOR FIELD p_used.
  SELECTION-SCREEN POSITION 25.
  PARAMETERS p_cust AS CHECKBOX DEFAULT 'X'.
  SELECTION-SCREEN COMMENT 27(17) c_cust FOR FIELD p_cust.
  SELECTION-SCREEN COMMENT 46(10) c_max FOR FIELD p_max.
  SELECTION-SCREEN POSITION 57.
  PARAMETERS p_max TYPE n LENGTH 3 DEFAULT '150'.
SELECTION-SCREEN END OF LINE.
SELECTION-SCREEN BEGIN OF LINE.
  SELECTION-SCREEN PUSHBUTTON 1(20) b_show USER-COMMAND show.
  SELECTION-SCREEN PUSHBUTTON 23(24) b_down USER-COMMAND down.
SELECTION-SCREEN END OF LINE.

*----------------------------------------------------------------------*
* Graph builder
*----------------------------------------------------------------------*
CLASS lcl_graph DEFINITION FINAL.
  PUBLIC SECTION.
    TYPES: BEGIN OF ty_node,
             type   TYPE ty_type,
             name   TYPE ty_name,
             depth  TYPE i,
             custom TYPE abap_bool,
           END OF ty_node,
           BEGIN OF ty_edge,
             s_type     TYPE ty_type,
             s_name     TYPE ty_name,
             t_type     TYPE ty_type,
             t_name     TYPE ty_name,
             relation   TYPE string,
             confidence TYPE string,
             weight     TYPE i,
             via        TYPE string,
             via_cnt    TYPE i,
           END OF ty_edge,
           BEGIN OF ty_ref,
             type TYPE ty_type,
             name TYPE ty_name,
             via  TYPE string,
           END OF ty_ref.

    DATA: mt_nodes     TYPE HASHED TABLE OF ty_node WITH UNIQUE KEY type name READ-ONLY,
          mt_edges     TYPE HASHED TABLE OF ty_edge WITH UNIQUE KEY s_type s_name t_type t_name relation READ-ONLY,
          mv_truncated TYPE abap_bool READ-ONLY.

    METHODS build
      IMPORTING iv_type TYPE ty_type
                iv_name TYPE ty_name
                iv_hops TYPE i
                iv_uses TYPE abap_bool
                iv_used TYPE abap_bool
                iv_cust TYPE abap_bool
                iv_max  TYPE i.
    METHODS to_json_lines
      RETURNING VALUE(rt_lines) TYPE string_table.

  PRIVATE SECTION.
    TYPES: BEGIN OF ty_owner,
             include TYPE programm,
             ref     TYPE ty_ref,
           END OF ty_owner,
           BEGIN OF ty_ootype,
             name TYPE ty_name,
             type TYPE ty_type,
           END OF ty_ootype,
           BEGIN OF ty_ooref,
             otype   TYPE c LENGTH 2,
             name    TYPE c LENGTH 120,
             include TYPE programm,
           END OF ty_ooref,
           BEGIN OF ty_cross,
             type    TYPE c LENGTH 1,
             name    TYPE c LENGTH 40,
             include TYPE programm,
           END OF ty_cross,
           ty_nodes_sorted TYPE SORTED TABLE OF ty_node WITH NON-UNIQUE KEY depth type name,
           ty_includes TYPE STANDARD TABLE OF programm WITH EMPTY KEY,
           ty_oorefs   TYPE STANDARD TABLE OF ty_ooref WITH EMPTY KEY,
           ty_crosses  TYPE STANDARD TABLE OF ty_cross WITH EMPTY KEY.

    CONSTANTS c_max_rows TYPE i VALUE 5000.   " safety limit per where-used read

    DATA: mt_queue    TYPE STANDARD TABLE OF ty_node WITH EMPTY KEY,
          mt_owner    TYPE HASHED TABLE OF ty_owner WITH UNIQUE KEY include,
          mt_ootype   TYPE HASHED TABLE OF ty_ootype WITH UNIQUE KEY name,
          mt_cust_inc TYPE RANGE OF programm,
          mv_cust     TYPE abap_bool,
          mv_max      TYPE i.

    METHODS expand_out IMPORTING is_node TYPE ty_node.
    METHODS expand_in  IMPORTING is_node TYPE ty_node.
    METHODS link
      IMPORTING is_node  TYPE ty_node          " node being expanded
                is_other TYPE ty_ref           " the neighbour
                iv_out   TYPE abap_bool        " abap_true: node -> other
                iv_rel   TYPE string
                iv_conf  TYPE string DEFAULT 'EXTRACTED'
                iv_via   TYPE string OPTIONAL.
    METHODS owner_of_include
      IMPORTING iv_include    TYPE programm
      RETURNING VALUE(rs_ref) TYPE ty_ref.
    METHODS oo_type
      IMPORTING iv_name        TYPE csequence
      RETURNING VALUE(rv_type) TYPE ty_type.
    METHODS is_custom
      IMPORTING iv_name          TYPE csequence
      RETURNING VALUE(rv_custom) TYPE abap_bool.
    METHODS pool_prefix
      IMPORTING iv_name          TYPE csequence
      RETURNING VALUE(rv_prefix) TYPE string.
    METHODS like_escape
      IMPORTING iv_value        TYPE csequence
      RETURNING VALUE(rv_value) TYPE string.
    METHODS add_oo_refs
      IMPORTING is_node TYPE ty_node
                it_refs TYPE ty_oorefs.
    METHODS add_cross_refs
      IMPORTING is_node  TYPE ty_node
                it_refs  TYPE ty_crosses.
    METHODS add_tables
      IMPORTING is_node   TYPE ty_node
                iv_master TYPE programm
                iv_conf   TYPE string.
    METHODS node_id
      IMPORTING iv_type      TYPE ty_type
                iv_name      TYPE ty_name
      RETURNING VALUE(rv_id) TYPE string.
    METHODS json_escape
      IMPORTING iv_value        TYPE csequence
      RETURNING VALUE(rv_value) TYPE string.
ENDCLASS.

CLASS lcl_graph IMPLEMENTATION.

  METHOD build.
    CLEAR: mt_nodes, mt_edges, mt_queue, mv_truncated, mt_cust_inc.
    mv_cust = iv_cust.
    mv_max  = iv_max.
    IF mv_max < 1.
      mv_max = 150.
    ENDIF.
    IF mv_cust = abap_true.
      " includes that belong to customer objects (used to pre-filter where-used reads)
      mt_cust_inc = VALUE #( sign = 'I' option = 'CP'
        ( low = 'Z*' ) ( low = 'Y*' ) ( low = 'LZ*' ) ( low = 'LY*' )
        ( low = 'SAPLZ*' ) ( low = 'SAPLY*' ) ( low = 'MZ*' ) ( low = 'MY*' )
        ( low = 'SAPMZ*' ) ( low = 'SAPMY*' ) ).
    ENDIF.

    DATA(ls_start) = VALUE ty_node( type = iv_type name = to_upper( iv_name ) depth = 0 ).
    ls_start-custom = is_custom( ls_start-name ).
    INSERT ls_start INTO TABLE mt_nodes.
    APPEND ls_start TO mt_queue.

    " breadth-first: the queue grows while we loop over it
    LOOP AT mt_queue INTO DATA(ls_node).
      IF ls_node-depth >= iv_hops.
        CONTINUE.
      ENDIF.
      IF iv_uses = abap_true.
        expand_out( ls_node ).
      ENDIF.
      IF iv_used = abap_true.
        expand_in( ls_node ).
      ENDIF.
    ENDLOOP.
  ENDMETHOD.

  METHOD expand_out.
    DATA: lt_incl   TYPE ty_includes,
          lt_oo     TYPE ty_oorefs,
          lt_cross  TYPE ty_crosses,
          lv_master TYPE programm,
          lv_conf   TYPE string VALUE 'EXTRACTED'.

    CASE is_node-type.
      WHEN 'CLAS' OR 'INTF'.
        DATA(lv_like) = like_escape( pool_prefix( is_node-name ) ) && '%'.
        SELECT otype, name, include FROM wbcrossgt
          WHERE include LIKE @lv_like ESCAPE '#' AND otype IN ('ME', 'TY')
          INTO TABLE @lt_oo UP TO @c_max_rows ROWS.
        SELECT type, name, include FROM cross
          WHERE include LIKE @lv_like ESCAPE '#' AND type IN ('F', 'R', 'T')
          INTO TABLE @lt_cross UP TO @c_max_rows ROWS.
        lv_master = pool_prefix( is_node-name ) && COND string( WHEN is_node-type = 'CLAS' THEN 'CP' ELSE 'IP' ).

        " inheritance and interfaces
        SELECT refclsname, reltype FROM seometarel
          WHERE clsname = @is_node-name AND version = '1'
          INTO TABLE @DATA(lt_rel).
        LOOP AT lt_rel INTO DATA(ls_rel).
          DATA(lv_reftype) = oo_type( ls_rel-refclsname ).
          IF lv_reftype IS INITIAL.
            CONTINUE.
          ENDIF.
          link( is_node  = is_node
                is_other = VALUE #( type = lv_reftype name = ls_rel-refclsname )
                iv_out   = abap_true
                iv_rel   = COND #( WHEN ls_rel-reltype = '1' THEN `implements` ELSE `extends` ) ).
        ENDLOOP.

      WHEN 'PROG'.
        lv_master = is_node-name.
        APPEND lv_master TO lt_incl.
        SELECT include FROM d010inc WHERE master = @lv_master APPENDING TABLE @lt_incl.

      WHEN 'FUGR'.
        " the function group node owns everything except the function module includes
        lv_master = |SAPL{ is_node-name }|.
        SELECT include FROM d010inc WHERE master = @lv_master INTO TABLE @DATA(lt_all).
        LOOP AT lt_all INTO DATA(lv_inc).
          IF owner_of_include( lv_inc )-type = 'FUGR'.
            APPEND lv_inc TO lt_incl.
          ENDIF.
        ENDLOOP.

      WHEN 'FUNC'.
        SELECT SINGLE pname, include FROM tfdir WHERE funcname = @is_node-name
          INTO @DATA(ls_tfdir).
        IF sy-subrc <> 0.
          RETURN.
        ENDIF.
        lv_master = ls_tfdir-pname.
        " SAPLxxx + 01 -> LxxxU01. Table usage is only known per function group.
        APPEND CONV programm( |L{ ls_tfdir-pname+4 }U{ ls_tfdir-include }| ) TO lt_incl.
        lv_conf = 'INFERRED'.

      WHEN 'TRAN'.
        SELECT SINGLE pgmna FROM tstc WHERE tcode = @is_node-name INTO @DATA(lv_pgmna).
        IF sy-subrc = 0 AND lv_pgmna IS NOT INITIAL.
          link( is_node = is_node is_other = owner_of_include( lv_pgmna ) iv_out = abap_true iv_rel = `calls` ).
        ENDIF.
        RETURN.

      WHEN OTHERS.   " TABL: nothing outgoing
        RETURN.
    ENDCASE.

    IF lt_incl IS NOT INITIAL.
      SELECT otype, name, include FROM wbcrossgt
        FOR ALL ENTRIES IN @lt_incl
        WHERE include = @lt_incl-table_line AND otype IN ('ME', 'TY')
        INTO TABLE @lt_oo.
      SELECT type, name, include FROM cross
        FOR ALL ENTRIES IN @lt_incl
        WHERE include = @lt_incl-table_line AND type IN ('F', 'R', 'T')
        INTO TABLE @lt_cross.
    ENDIF.

    add_oo_refs( is_node = is_node it_refs = lt_oo ).
    add_cross_refs( is_node = is_node it_refs = lt_cross ).
    add_tables( is_node = is_node iv_master = lv_master iv_conf = lv_conf ).
  ENDMETHOD.

  METHOD add_oo_refs.
    " WBCROSSGT name: 'ZCL_X' (type use) or 'ZCL_X\ME:METHOD' (method call)
    LOOP AT it_refs INTO DATA(ls_ref).
      SPLIT ls_ref-name AT '\' INTO DATA(lv_cls) DATA(lv_rest).
      DATA(lv_type) = oo_type( lv_cls ).
      IF lv_type IS INITIAL.      " DDIC type, not a class or interface
        CONTINUE.
      ENDIF.
      DATA(lv_via) = owner_of_include( ls_ref-include )-via.
      IF ls_ref-otype = 'ME' AND strlen( lv_rest ) > 3.
        lv_via = COND #( WHEN lv_via IS INITIAL THEN lv_rest+3 ELSE |{ lv_via } -> { lv_rest+3 }| ).
      ENDIF.
      link( is_node  = is_node
            is_other = VALUE #( type = lv_type name = lv_cls )
            iv_out   = abap_true
            iv_rel   = COND #( WHEN ls_ref-otype = 'ME' THEN `calls` ELSE `references` )
            iv_via   = lv_via ).
    ENDLOOP.
  ENDMETHOD.

  METHOD add_cross_refs.
    " CROSS type: F = function module, R = program (SUBMIT), T = transaction
    LOOP AT it_refs INTO DATA(ls_ref).
      link( is_node  = is_node
            is_other = VALUE #( type = SWITCH #( ls_ref-type WHEN 'F' THEN 'FUNC' WHEN 'R' THEN 'PROG' ELSE 'TRAN' )
                                name = ls_ref-name )
            iv_out   = abap_true
            iv_rel   = `calls`
            iv_via   = owner_of_include( ls_ref-include )-via ).
    ENDLOOP.
  ENDMETHOD.

  METHOD add_tables.
    " D010TAB lists every DDIC table a program refers to (SQL access or type reference)
    IF iv_master IS INITIAL.
      RETURN.
    ENDIF.
    SELECT d~tabname FROM d010tab AS d
      INNER JOIN dd02l AS t ON t~tabname = d~tabname
      WHERE d~master = @iv_master AND t~as4local = 'A'
        AND t~tabclass IN ('TRANSP', 'VIEW', 'CLUSTER', 'POOL')
      INTO TABLE @DATA(lt_tabs).
    LOOP AT lt_tabs INTO DATA(ls_tab).
      link( is_node  = is_node
            is_other = VALUE #( type = 'TABL' name = ls_tab-tabname )
            iv_out   = abap_true
            iv_rel   = `uses_table`
            iv_conf  = iv_conf ).
    ENDLOOP.
  ENDMETHOD.

  METHOD expand_in.
    DATA: lt_oo    TYPE ty_oorefs,
          lt_cross TYPE ty_crosses,
          ls_src   TYPE ty_ref.

    CASE is_node-type.
      WHEN 'CLAS' OR 'INTF'.
        DATA(lv_like) = like_escape( is_node-name ) && '\%'.
        SELECT otype, name, include FROM wbcrossgt
          WHERE otype IN ('ME', 'TY')
            AND ( name = @is_node-name OR name LIKE @lv_like ESCAPE '#' )
            AND include IN @mt_cust_inc
          INTO TABLE @lt_oo UP TO @c_max_rows ROWS.
        LOOP AT lt_oo INTO DATA(ls_oo).
          ls_src = owner_of_include( ls_oo-include ).
          SPLIT ls_oo-name AT '\' INTO DATA(lv_cls) DATA(lv_rest).
          IF ls_oo-otype = 'ME' AND strlen( lv_rest ) > 3.
            ls_src-via = COND #( WHEN ls_src-via IS INITIAL THEN lv_rest+3 ELSE |{ ls_src-via } -> { lv_rest+3 }| ).
          ENDIF.
          link( is_node = is_node is_other = ls_src iv_out = abap_false iv_via = ls_src-via
                iv_rel  = COND #( WHEN ls_oo-otype = 'ME' THEN `calls` ELSE `references` ) ).
        ENDLOOP.

        " subclasses and implementers
        SELECT clsname, reltype FROM seometarel
          WHERE refclsname = @is_node-name AND version = '1'
          INTO TABLE @DATA(lt_rel) UP TO @c_max_rows ROWS.
        LOOP AT lt_rel INTO DATA(ls_rel).
          DATA(lv_subtype) = oo_type( ls_rel-clsname ).
          IF lv_subtype IS INITIAL.
            CONTINUE.
          ENDIF.
          link( is_node  = is_node
                is_other = VALUE #( type = lv_subtype name = ls_rel-clsname )
                iv_out   = abap_false
                iv_rel   = COND #( WHEN ls_rel-reltype = '1' THEN `implements` ELSE `extends` ) ).
        ENDLOOP.

      WHEN 'FUNC' OR 'PROG' OR 'TRAN'.
        DATA(lv_ctype) = SWITCH char1( is_node-type WHEN 'FUNC' THEN 'F' WHEN 'PROG' THEN 'R' ELSE 'T' ).
        SELECT type, name, include FROM cross
          WHERE type = @lv_ctype AND name = @is_node-name AND include IN @mt_cust_inc
          INTO TABLE @lt_cross UP TO @c_max_rows ROWS.
        LOOP AT lt_cross INTO DATA(ls_cross).
          ls_src = owner_of_include( ls_cross-include ).
          link( is_node = is_node is_other = ls_src iv_out = abap_false iv_rel = `calls` iv_via = ls_src-via ).
        ENDLOOP.
        IF is_node-type = 'PROG'.
          SELECT tcode FROM tstc WHERE pgmna = @is_node-name INTO TABLE @DATA(lt_tcodes).
          LOOP AT lt_tcodes INTO DATA(ls_tcode).
            link( is_node = is_node is_other = VALUE #( type = 'TRAN' name = ls_tcode-tcode )
                  iv_out  = abap_false iv_rel = `calls` ).
          ENDLOOP.
        ENDIF.

      WHEN 'TABL'.
        SELECT master FROM d010tab
          WHERE tabname = @is_node-name AND master IN @mt_cust_inc
          INTO TABLE @DATA(lt_masters) UP TO @c_max_rows ROWS.
        LOOP AT lt_masters INTO DATA(ls_master).
          link( is_node = is_node is_other = owner_of_include( ls_master-master )
                iv_out  = abap_false iv_rel = `uses_table` ).
        ENDLOOP.

      WHEN OTHERS.   " FUGR: reached through its function modules
        RETURN.
    ENDCASE.
  ENDMETHOD.

  METHOD link.
    DATA ls_edge TYPE ty_edge.

    IF is_other-type IS INITIAL OR is_other-name IS INITIAL.
      RETURN.
    ENDIF.
    IF is_other-type = is_node-type AND is_other-name = is_node-name.
      RETURN.   " reference to itself
    ENDIF.

    " make sure the neighbour is a node (respecting filter and node limit)
    IF NOT line_exists( mt_nodes[ type = is_other-type name = is_other-name ] ).
      DATA(lv_custom) = is_custom( is_other-name ).
      IF mv_cust = abap_true AND lv_custom = abap_false.
        RETURN.
      ENDIF.
      IF lines( mt_nodes ) >= mv_max.
        mv_truncated = abap_true.
        RETURN.
      ENDIF.
      DATA(ls_new) = VALUE ty_node( type = is_other-type name = is_other-name
                                    depth = is_node-depth + 1 custom = lv_custom ).
      INSERT ls_new INTO TABLE mt_nodes.
      APPEND ls_new TO mt_queue.
    ENDIF.

    IF iv_out = abap_true.
      ls_edge = VALUE #( s_type = is_node-type  s_name = is_node-name
                         t_type = is_other-type t_name = is_other-name ).
    ELSE.
      ls_edge = VALUE #( s_type = is_other-type s_name = is_other-name
                         t_type = is_node-type  t_name = is_node-name ).
    ENDIF.
    ls_edge-relation = iv_rel.

    ASSIGN mt_edges[ s_type = ls_edge-s_type s_name = ls_edge-s_name
                     t_type = ls_edge-t_type t_name = ls_edge-t_name
                     relation = ls_edge-relation ] TO FIELD-SYMBOL(<ls_edge>).
    IF sy-subrc <> 0.
      ls_edge-confidence = iv_conf.
      INSERT ls_edge INTO TABLE mt_edges ASSIGNING <ls_edge>.
    ENDIF.
    <ls_edge>-weight = <ls_edge>-weight + 1.
    IF iv_via IS NOT INITIAL AND <ls_edge>-via_cnt < 6 AND NOT <ls_edge>-via CS iv_via.
      <ls_edge>-via = COND #( WHEN <ls_edge>-via IS INITIAL THEN iv_via ELSE |{ <ls_edge>-via }; { iv_via }| ).
      <ls_edge>-via_cnt = <ls_edge>-via_cnt + 1.
    ENDIF.
  ENDMETHOD.

  METHOD owner_of_include.
    " Maps an include (or main program) name to the object that owns it.
    DATA: lv_group TYPE string,
          lv_no    TYPE string,
          ls_key   TYPE seocpdkey.

    READ TABLE mt_owner INTO DATA(ls_cached) WITH TABLE KEY include = iv_include.
    IF sy-subrc = 0.
      rs_ref = ls_cached-ref.
      RETURN.
    ENDIF.

    IF strlen( iv_include ) > 30.
      " class / interface pool: 30 characters padded with '=', then CP, CU, CM001, IP, IU ...
      DATA(lv_cls) = iv_include(30).
      TRANSLATE lv_cls USING '= '.
      rs_ref-name = lv_cls.
      DATA(lv_suffix) = iv_include+30.
      rs_ref-type = COND #( WHEN lv_suffix(1) = 'I' THEN 'INTF' ELSE 'CLAS' ).
      IF strlen( lv_suffix ) >= 2 AND lv_suffix(2) = 'CM'.
        cl_oo_classname_service=>get_method_by_include(
          EXPORTING  incname = iv_include
          RECEIVING  mtdkey  = ls_key
          EXCEPTIONS OTHERS  = 1 ).
        IF sy-subrc = 0.
          rs_ref-via = ls_key-cpdname.
        ENDIF.
      ENDIF.

    ELSEIF strlen( iv_include ) > 4 AND iv_include(4) = 'SAPL'.
      rs_ref = VALUE #( type = 'FUGR' name = iv_include+4 ).

    ELSE.
      " function module include LxxxUnn ?
      FIND REGEX '^L(.+)U(\d\d)$' IN iv_include SUBMATCHES lv_group lv_no.
      IF sy-subrc = 0.
        DATA(lv_pname) = CONV pname( |SAPL{ lv_group }| ).
        SELECT SINGLE funcname FROM tfdir
          WHERE pname = @lv_pname AND include = @lv_no
          INTO @DATA(lv_func).
        IF sy-subrc = 0.
          rs_ref = VALUE #( type = 'FUNC' name = lv_func ).
        ENDIF.
      ENDIF.

      IF rs_ref IS INITIAL.
        " ordinary include: find a main program that uses it
        SELECT master FROM d010inc WHERE include = @iv_include
          ORDER BY master
          INTO @DATA(lv_master) UP TO 1 ROWS.
        ENDSELECT.
        IF sy-subrc = 0 AND lv_master <> iv_include.
          rs_ref = owner_of_include( lv_master ).
          rs_ref-via = iv_include.
        ELSE.
          rs_ref = VALUE #( type = 'PROG' name = iv_include ).
        ENDIF.
      ENDIF.
    ENDIF.

    INSERT VALUE #( include = iv_include ref = rs_ref ) INTO TABLE mt_owner.
  ENDMETHOD.

  METHOD oo_type.
    DATA(lv_name) = CONV ty_name( iv_name ).
    IF lv_name IS INITIAL OR strlen( iv_name ) > 30.
      RETURN.
    ENDIF.
    READ TABLE mt_ootype INTO DATA(ls_cached) WITH TABLE KEY name = lv_name.
    IF sy-subrc <> 0.
      ls_cached-name = lv_name.
      SELECT SINGLE clstype FROM seoclass WHERE clsname = @lv_name INTO @DATA(lv_clstype).
      IF sy-subrc = 0.
        ls_cached-type = COND #( WHEN lv_clstype = '1' THEN 'INTF' ELSE 'CLAS' ).
      ENDIF.
      INSERT ls_cached INTO TABLE mt_ootype.
    ENDIF.
    rv_type = ls_cached-type.
  ENDMETHOD.

  METHOD is_custom.
    rv_custom = xsdbool( iv_name CP 'Z*' OR iv_name CP 'Y*' ).
  ENDMETHOD.

  METHOD pool_prefix.
    " class name padded to 30 characters with '=' (prefix of all its include names)
    rv_prefix = |{ iv_name WIDTH = 30 PAD = '=' }|.
  ENDMETHOD.

  METHOD like_escape.
    " '_' is a wildcard in LIKE and is very common in ABAP names
    rv_value = replace( val = iv_value sub = '_' with = '#_' occ = 0 ).
  ENDMETHOD.

  METHOD node_id.
    rv_id = to_lower( |abap_{ iv_type }_{ iv_name }| ).
    REPLACE ALL OCCURRENCES OF REGEX '[^a-z0-9_]+' IN rv_id WITH '_'.
  ENDMETHOD.

  METHOD json_escape.
    rv_value = iv_value.
    REPLACE ALL OCCURRENCES OF '\' IN rv_value WITH '\\'.
    REPLACE ALL OCCURRENCES OF '"' IN rv_value WITH '\"'.
  ENDMETHOD.

  METHOD to_json_lines.
    " Graphify graph.json schema (plus a few extra fields used by the panel)
    DATA lv_sep TYPE string.

    APPEND `{"directed": false, "multigraph": false,` TO rt_lines.
    APPEND |"graph": \{"schema_version": 1, "generator": "ZABAP_GRAPH_PANEL 0.1", "system": "{ sy-sysid }"\},| TO rt_lines.
    APPEND |"truncated": { COND string( WHEN mv_truncated = abap_true THEN `true` ELSE `false` ) },| TO rt_lines.
    APPEND `"nodes": [` TO rt_lines.

    DATA(lt_nodes) = CONV ty_nodes_sorted( mt_nodes ).
    CLEAR lv_sep.
    LOOP AT lt_nodes INTO DATA(ls_node).
      DATA(lv_kind) = SWITCH string( ls_node-type
        WHEN 'CLAS' THEN `class`    WHEN 'INTF' THEN `interface` WHEN 'PROG' THEN `program`
        WHEN 'FUGR' THEN `function_group` WHEN 'FUNC' THEN `function`
        WHEN 'TABL' THEN `table`    ELSE `transaction` ).
      APPEND |{ lv_sep }\{"id": "{ node_id( iv_type = ls_node-type iv_name = ls_node-name ) }", | &&
             |"label": "{ json_escape( ls_node-name ) }", "norm_label": "{ json_escape( to_lower( ls_node-name ) ) }", | &&
             |"file_type": "code", "source_file": "", "source_location": "", "_origin": "ast", | &&
             |"metadata": \{"language": "abap", "kind": "{ lv_kind }", "abap_type": "{ ls_node-type }", | &&
             |"depth": { ls_node-depth }, | &&
             |"custom": { COND string( WHEN ls_node-custom = abap_true THEN `true` ELSE `false` ) }\}\}| TO rt_lines.
      lv_sep = `,`.
    ENDLOOP.

    APPEND `],` TO rt_lines.
    APPEND `"links": [` TO rt_lines.
    CLEAR lv_sep.
    LOOP AT mt_edges INTO DATA(ls_edge).
      APPEND |{ lv_sep }\{"source": "{ node_id( iv_type = ls_edge-s_type iv_name = ls_edge-s_name ) }", | &&
             |"target": "{ node_id( iv_type = ls_edge-t_type iv_name = ls_edge-t_name ) }", | &&
             |"relation": "{ ls_edge-relation }", "confidence": "{ ls_edge-confidence }", | &&
             |"confidence_score": { COND string( WHEN ls_edge-confidence = 'EXTRACTED' THEN `1.0` ELSE `0.7` ) }, | &&
             |"source_file": "", "source_location": "", "_origin": "ast", "weight": { ls_edge-weight }, | &&
             |"via": "{ json_escape( ls_edge-via ) }"\}| TO rt_lines.
      lv_sep = `,`.
    ENDLOOP.
    APPEND `],` TO rt_lines.
    APPEND `"hyperedges": []}` TO rt_lines.
  ENDMETHOD.

ENDCLASS.

*----------------------------------------------------------------------*
* Docking panel
*----------------------------------------------------------------------*
CLASS lcl_app DEFINITION FINAL.
  PUBLIC SECTION.
    CLASS-DATA: gv_force     TYPE abap_bool,
                gv_pend_type TYPE ty_type,
                gv_pend_name TYPE ty_name.
    CLASS-METHODS pbo.
    CLASS-METHODS download.
    CLASS-METHODS on_sapevent FOR EVENT sapevent OF cl_gui_html_viewer
      IMPORTING action getdata.
  PRIVATE SECTION.
    TYPES: ty_html_line TYPE c LENGTH 255,
           ty_html_tab  TYPE STANDARD TABLE OF ty_html_line WITH EMPTY KEY.
    CLASS-DATA: go_dock     TYPE REF TO cl_gui_docking_container,
                go_html     TYPE REF TO cl_gui_html_viewer,
                go_graph    TYPE REF TO lcl_graph,
                gv_last_sig TYPE string.
    CLASS-METHODS signature RETURNING VALUE(rv_sig) TYPE string.
    CLASS-METHODS rebuild.
    CLASS-METHODS show_html IMPORTING iv_json TYPE string.
    CLASS-METHODS html_template RETURNING VALUE(rv_html) TYPE string.
    CLASS-METHODS navigate IMPORTING iv_type TYPE ty_type iv_name TYPE ty_name.
ENDCLASS.

CLASS lcl_app IMPLEMENTATION.

  METHOD pbo.
    IF go_dock IS INITIAL.
      go_dock = NEW #( repid = sy-repid
                       dynnr = sy-dynnr
                       side  = cl_gui_docking_container=>dock_at_bottom
                       ratio = 80 ).
      go_html = NEW #( parent = go_dock ).
      go_html->set_registered_events(
        VALUE #( ( eventid = cl_gui_html_viewer=>m_id_sapevent appl_event = abap_false ) ) ).
      SET HANDLER on_sapevent FOR go_html.
      go_graph = NEW #( ).
      gv_force = abap_true.
    ENDIF.

    " redraw only when the input changed (or Show graph was pressed)
    IF gv_force = abap_true OR signature( ) <> gv_last_sig.
      rebuild( ).
    ENDIF.
  ENDMETHOD.

  METHOD signature.
    rv_sig = |{ p_type }/{ p_name }/{ p_hops }/{ p_uses }{ p_used }{ p_cust }/{ p_max }|.
  ENDMETHOD.

  METHOD rebuild.
    gv_force    = abap_false.
    gv_last_sig = signature( ).

    IF p_name IS INITIAL.
      show_html( `{"nodes": [], "links": [], "message": "Enter an object name and choose Show graph."}` ).
      RETURN.
    ENDIF.

    go_graph->build( iv_type = p_type
                     iv_name = p_name
                     iv_hops = CONV #( p_hops )
                     iv_uses = p_uses
                     iv_used = p_used
                     iv_cust = p_cust
                     iv_max  = CONV #( p_max ) ).

    IF lines( go_graph->mt_nodes ) <= 1.
      show_html( |\{"nodes": [], "links": [], "message": "No where-used data found for { p_type } { p_name }| &&
                 |. Check the name, or switch off the Z/Y filter."\}| ).
    ELSE.
      show_html( concat_lines_of( table = go_graph->to_json_lines( ) sep = cl_abap_char_utilities=>newline ) ).
    ENDIF.
    IF go_graph->mv_truncated = abap_true.
      MESSAGE |Graph truncated at { p_max } objects. Reduce hops or raise the limit.| TYPE 'S'.
    ENDIF.
  ENDMETHOD.

  METHOD show_html.
    DATA: lt_html TYPE ty_html_tab,
          lv_url  TYPE c LENGTH 1024.

    DATA(lv_html) = html_template( ).
    REPLACE FIRST OCCURRENCE OF `__GRAPH__` IN lv_html WITH iv_json.

    DATA(lv_len) = strlen( lv_html ).
    DATA(lv_off) = 0.
    WHILE lv_off < lv_len.
      DATA(lv_chunk) = nmin( val1 = 255 val2 = lv_len - lv_off ).
      APPEND CONV ty_html_line( lv_html+lv_off(lv_chunk) ) TO lt_html.
      lv_off = lv_off + lv_chunk.
    ENDWHILE.

    go_html->load_data(
      EXPORTING  type         = 'text'
                 subtype      = 'html'
      IMPORTING  assigned_url = lv_url
      CHANGING   data_table   = lt_html
      EXCEPTIONS OTHERS       = 1 ).
    IF sy-subrc <> 0.
      MESSAGE 'Could not load the graph page into the HTML control.' TYPE 'S' DISPLAY LIKE 'E'.
      RETURN.
    ENDIF.
    go_html->show_url( EXPORTING url = lv_url EXCEPTIONS OTHERS = 1 ).
  ENDMETHOD.

  METHOD on_sapevent.
    " sapevent:NAV?type=CLAS&name=ZCL_X     (double-click / Open in editor)
    " sapevent:FOCUS?type=CLAS&name=ZCL_X   (Re-center here)
    DATA: lv_type TYPE ty_type,
          lv_name TYPE ty_name.

    SPLIT getdata AT '&' INTO TABLE DATA(lt_parts).
    LOOP AT lt_parts INTO DATA(lv_part).
      SPLIT lv_part AT '=' INTO DATA(lv_key) DATA(lv_value).
      lv_value = cl_http_utility=>unescape_url( lv_value ).
      CASE to_upper( lv_key ).
        WHEN 'TYPE'.
          lv_type = to_upper( lv_value ).
        WHEN 'NAME'.
          lv_name = to_upper( lv_value ).
      ENDCASE.
    ENDLOOP.
    IF lv_type IS INITIAL OR lv_name IS INITIAL.
      RETURN.
    ENDIF.

    CASE to_upper( action ).
      WHEN 'NAV'.
        navigate( iv_type = lv_type iv_name = lv_name ).
      WHEN 'FOCUS'.
        " redraw now, then trigger a screen round trip so the input fields follow
        gv_pend_type = lv_type.
        gv_pend_name = lv_name.
        p_type = lv_type.
        p_name = lv_name.
        rebuild( ).
        cl_gui_cfw=>set_new_ok_code( 'REFR' ).
    ENDCASE.
  ENDMETHOD.

  METHOD navigate.
    CALL FUNCTION 'RS_TOOL_ACCESS'
      EXPORTING
        operation           = 'SHOW'
        object_name         = iv_name
        object_type         = iv_type
        in_new_window       = abap_true
      EXCEPTIONS
        not_executed        = 1
        invalid_object_type = 2
        OTHERS              = 3.
    IF sy-subrc <> 0.
      MESSAGE |Could not open { iv_type } { iv_name }.| TYPE 'S' DISPLAY LIKE 'W'.
    ENDIF.
  ENDMETHOD.

  METHOD download.
    DATA: lv_file TYPE string,
          lv_path TYPE string,
          lv_full TYPE string,
          lv_act  TYPE i.

    IF go_graph IS INITIAL OR lines( go_graph->mt_nodes ) <= 1.
      MESSAGE 'Show a graph first.' TYPE 'S' DISPLAY LIKE 'W'.
      RETURN.
    ENDIF.

    cl_gui_frontend_services=>file_save_dialog(
      EXPORTING  default_extension = 'json'
                 default_file_name = 'graph.json'
                 file_filter       = 'JSON (*.json)|*.json|'
      CHANGING   filename          = lv_file
                 path              = lv_path
                 fullpath          = lv_full
                 user_action       = lv_act
      EXCEPTIONS OTHERS            = 1 ).
    IF sy-subrc <> 0 OR lv_act <> cl_gui_frontend_services=>action_ok OR lv_full IS INITIAL.
      RETURN.
    ENDIF.

    DATA(lt_lines) = go_graph->to_json_lines( ).
    cl_gui_frontend_services=>gui_download(
      EXPORTING  filename = lv_full
                 filetype = 'ASC'
                 codepage = '4110'      " UTF-8
      CHANGING   data_tab = lt_lines
      EXCEPTIONS OTHERS   = 1 ).
    IF sy-subrc = 0.
      MESSAGE |Saved { lines( go_graph->mt_nodes ) } objects, { lines( go_graph->mt_edges ) } links to { lv_full }| TYPE 'S'.
    ELSE.
      MESSAGE 'Download failed.' TYPE 'S' DISPLAY LIKE 'E'.
    ENDIF.
  ENDMETHOD.

  METHOD html_template.
    " Plain ES5 + SVG, no external libraries, so it works offline and in
    " both the IE and the Edge (WebView2) HTML control.
    DATA(lt_html) = VALUE string_table(
      ( `<!DOCTYPE html>` )
      ( `<html><head>` )
      ( `<meta http-equiv="X-UA-Compatible" content="IE=edge">` )
      ( `<meta charset="utf-8">` )
      ( `<style>` )
      ( `html,body{margin:0;height:100%;overflow:hidden;font-family:Segoe UI,Arial,sans-serif;font-size:12px;background:#fafafa;color:#1f2937}` )
      ( `#bar{position:absolute;top:0;left:0;right:0;height:30px;line-height:30px;padding:0 8px;background:#eef1f5;border-bottom:1px solid #cbd2dc;white-space:nowrap;overflow:hidden}` )
      ( `#bar button{font-size:12px;margin-left:6px}` )
      ( `#q{width:130px;font-size:12px;margin-left:10px}` )
      ( `#sel{font-weight:bold;margin-left:10px}` )
      ( `#leg{position:absolute;right:8px;bottom:6px;background:#fff;border:1px solid #cbd2dc;padding:4px 8px;line-height:16px}` )
      ( `#leg i{display:inline-block;width:10px;height:10px;border-radius:5px;margin:0 4px 0 8px}` )
      ( `#msg{position:absolute;top:45%;left:0;right:0;text-align:center;color:#6b7280;font-size:14px}` )
      ( `svg{position:absolute;top:31px;left:0}` )
      ( `.lbl{font-size:11px;fill:#1f2937}` )
      ( `.elbl{font-size:10px;fill:#374151}` )
      ( `.node{cursor:pointer}` )
      ( `</style></head>` )
      ( `<body>` )
      ( `<div id="bar"><span id="info"></span><span id="sel"></span>` )
      ( `<button id="bOpen" disabled>Open in editor</button><button id="bFocus" disabled>Re-center here</button>` )
      ( `<input id="q" placeholder="Find node + Enter"></div>` )
      ( `<svg id="svg" xmlns="http://www.w3.org/2000/svg"><g id="view"><g id="gl"></g><g id="gn"></g></g></svg>` )
      ( `<div id="leg"></div><div id="msg"></div>` )
      ( `<script>` )
      ( `var G = __GRAPH__;` )
      ( `var COL = {CLAS:'#2563eb',INTF:'#7c3aed',PROG:'#059669',FUNC:'#d97706',FUGR:'#92400e',TABL:'#dc2626',TRAN:'#0891b2'};` )
      ( `var NAME = {CLAS:'Class',INTF:'Interface',PROG:'Program',FUNC:'Function module',FUGR:'Function group',TABL:'Table',TRAN:'Transaction'};` )
      ( `var NS = 'http://www.w3.org/2000/svg';` )
      ( `var svg = document.getElementById('svg'), view = document.getElementById('view');` )
      ( `var gl = document.getElementById('gl'), gn = document.getElementById('gn');` )
      ( `var nodes = G.nodes || [], links = [], byId = {}, sel = null;` )
      ( `var tx = 0, ty = 0, sc = 1, W = 800, H = 500, i, j;` )
      ( `function el(n, a, p) { var e = document.createElementNS(NS, n), k; for (k in a) { e.setAttribute(k, a[k]); } if (p) { p.appendChild(e); } return e; }` )
      ( `function size() { W = document.documentElement.clientWidth; H = document.documentElement.clientHeight - 31; svg.setAttribute('width', W); svg.setAttribute('height', H); }` )
      ( `size();` )
      ( `for (i = 0; i < nodes.length; i++) {` )
      ( `  var n = nodes[i]; n.t = n.metadata.abap_type; n.d = n.metadata.depth; n.deg = 0; n.nb = {}; byId[n.id] = n;` )
      ( `}` )
      ( `// merge parallel edges (same direction) into one drawn line` )
      ( `var pair = {};` )
      ( `for (i = 0; i < (G.links || []).length; i++) {` )
      ( `  var l = G.links[i], a = byId[l.source], b = byId[l.target];` )
      ( `  if (!a || !b) { continue; }` )
      ( `  var key = l.source + '>' + l.target, m = pair[key];` )
      ( `  if (!m) { m = pair[key] = {a: a, b: b, rel: [], tip: [], inf: false}; links.push(m); a.deg++; b.deg++; a.nb[b.id] = 1; b.nb[a.id] = 1; }` )
      ( `  m.rel.push(l.relation);` )
      ( `  m.tip.push(l.relation + ' (' + l.weight + 'x)' + (l.via ? ': ' + l.via : '') + (l.confidence !== 'EXTRACTED' ? ' [' + l.confidence + ']' : ''));` )
      ( `  if (l.confidence !== 'EXTRACTED') { m.inf = true; }` )
      ( `}` )
      ( `// ---- layout: rings by depth, then a short force simulation ----` )
      ( `function layout() {` )
      ( `  var cx = W / 2, cy = H / 2, cnt = {}, idx = {}, it, dx, dy, d, f, a, b, K = 90;` )
      ( `  for (i = 0; i < nodes.length; i++) { cnt[nodes[i].d] = (cnt[nodes[i].d] || 0) + 1; }` )
      ( `  for (i = 0; i < nodes.length; i++) {` )
      ( `    a = nodes[i]; idx[a.d] = (idx[a.d] || 0) + 1;` )
      ( `    var ang = 2 * Math.PI * idx[a.d] / cnt[a.d] + a.d * 0.5, r = a.d * 170;` )
      ( `    a.x = cx + r * Math.cos(ang); a.y = cy + r * Math.sin(ang);` )
      ( `  }` )
      ( `  for (it = 0; it < 300; it++) {` )
      ( `    var t = 20 * (1 - it / 300) + 0.5;` )
      ( `    for (i = 0; i < nodes.length; i++) { nodes[i].fx = 0; nodes[i].fy = 0; }` )
      ( `    for (i = 0; i < nodes.length; i++) {` )
      ( `      for (j = i + 1; j < nodes.length; j++) {` )
      ( `        a = nodes[i]; b = nodes[j]; dx = a.x - b.x; dy = a.y - b.y; d = Math.sqrt(dx * dx + dy * dy) || 0.01;` )
      ( `        f = K * K / d; if (d > 600) { continue; }` )
      ( `        a.fx += dx / d * f; a.fy += dy / d * f; b.fx -= dx / d * f; b.fy -= dy / d * f;` )
      ( `      }` )
      ( `    }` )
      ( `    for (i = 0; i < links.length; i++) {` )
      ( `      a = links[i].a; b = links[i].b; dx = a.x - b.x; dy = a.y - b.y; d = Math.sqrt(dx * dx + dy * dy) || 0.01;` )
      ( `      f = d * d / (K * 1.6);` )
      ( `      a.fx -= dx / d * f; a.fy -= dy / d * f; b.fx += dx / d * f; b.fy += dy / d * f;` )
      ( `    }` )
      ( `    for (i = 0; i < nodes.length; i++) {` )
      ( `      a = nodes[i]; a.fx += (cx - a.x) * 0.03; a.fy += (cy - a.y) * 0.05;` )
      ( `      d = Math.sqrt(a.fx * a.fx + a.fy * a.fy) || 0.01; f = Math.min(d, t);` )
      ( `      if (a.d === 0) { a.x = cx; a.y = cy; } else { a.x += a.fx / d * f; a.y += a.fy / d * f; }` )
      ( `    }` )
      ( `  }` )
      ( `}` )
      ( `function rad(n) { return (n.d === 0 ? 12 : 7) + Math.min(n.deg, 10) * 0.6; }` )
      ( `function ev(action, n) { window.location.href = 'sapevent:' + action + '?type=' + encodeURIComponent(n.t) + '&name=' + encodeURIComponent(n.label); }` )
      ( `function build() {` )
      ( `  var n, g, l;` )
      ( `  for (i = 0; i < links.length; i++) {` )
      ( `    l = links[i]; l.g = el('g', {}, gl);` )
      ( `    l.line = el('line', {stroke: '#9aa3af', 'stroke-width': 1.2}, l.g);` )
      ( `    if (l.inf) { l.line.setAttribute('stroke-dasharray', '4,3'); }` )
      ( `    l.arrow = el('polygon', {fill: '#9aa3af'}, l.g);` )
      ( `    l.text = el('text', {'class': 'elbl', 'text-anchor': 'middle', display: 'none'}, l.g);` )
      ( `    l.text.appendChild(document.createTextNode(l.rel.join(', ')));` )
      ( `    el('title', {}, l.g).appendChild(document.createTextNode(l.a.label + ' -> ' + l.b.label + '\n' + l.tip.join('\n')));` )
      ( `  }` )
      ( `  for (i = 0; i < nodes.length; i++) {` )
      ( `    n = nodes[i]; g = n.g = el('g', {'class': 'node'}, gn); g.__n = n;` )
      ( `    n.c = el('circle', {r: rad(n), fill: COL[n.t] || '#6b7280', stroke: n.d === 0 ? '#111827' : '#fff',` )
      ( `      'stroke-width': n.d === 0 ? 3 : 1.5, 'fill-opacity': n.metadata.custom ? 1 : 0.45}, g);` )
      ( `    el('text', {'class': 'lbl', x: rad(n) + 3, y: 4}, g).appendChild(document.createTextNode(n.label));` )
      ( `    el('title', {}, g).appendChild(document.createTextNode((NAME[n.t] || n.t) + ' ' + n.label + '\nDouble-click: open in editor'));` )
      ( `  }` )
      ( `}` )
      ( `function place() {` )
      ( `  var l, a, b, dx, dy, d, ux, uy, ex, ey, n;` )
      ( `  for (i = 0; i < nodes.length; i++) { n = nodes[i]; n.g.setAttribute('transform', 'translate(' + n.x + ',' + n.y + ')'); }` )
      ( `  for (i = 0; i < links.length; i++) {` )
      ( `    l = links[i]; a = l.a; b = l.b; dx = b.x - a.x; dy = b.y - a.y; d = Math.sqrt(dx * dx + dy * dy) || 0.01; ux = dx / d; uy = dy / d;` )
      ( `    ex = b.x - ux * (rad(b) + 2); ey = b.y - uy * (rad(b) + 2);` )
      ( `    l.line.setAttribute('x1', a.x); l.line.setAttribute('y1', a.y); l.line.setAttribute('x2', ex - ux * 6); l.line.setAttribute('y2', ey - uy * 6);` )
      ( `    l.arrow.setAttribute('points', ex + ',' + ey + ' ' + (ex - ux * 8 - uy * 3.5) + ',' + (ey - uy * 8 + ux * 3.5) + ' ' + (ex - ux * 8 + uy * 3.5) + ',' + (ey - uy * 8 - ux * 3.5));` )
      ( `    l.text.setAttribute('x', (a.x + b.x) / 2); l.text.setAttribute('y', (a.y + b.y) / 2 - 3);` )
      ( `  }` )
      ( `  view.setAttribute('transform', 'translate(' + tx + ',' + ty + ') scale(' + sc + ')');` )
      ( `}` )
      ( `function select(n) {` )
      ( `  var l, on, k;` )
      ( `  sel = n;` )
      ( `  for (i = 0; i < nodes.length; i++) { k = nodes[i]; k.g.setAttribute('opacity', (!n || k === n || n.nb[k.id]) ? 1 : 0.12); }` )
      ( `  for (i = 0; i < links.length; i++) {` )
      ( `    l = links[i]; on = n && (l.a === n || l.b === n);` )
      ( `    l.g.setAttribute('opacity', (!n || on) ? 1 : 0.06);` )
      ( `    l.text.setAttribute('display', on ? 'inline' : 'none');` )
      ( `    l.line.setAttribute('stroke', on ? (l.a === n ? '#1d4ed8' : '#b91c1c') : '#9aa3af');` )
      ( `    l.arrow.setAttribute('fill', on ? (l.a === n ? '#1d4ed8' : '#b91c1c') : '#9aa3af');` )
      ( `  }` )
      ( `  document.getElementById('sel').innerHTML = '';` )
      ( `  if (n) { document.getElementById('sel').appendChild(document.createTextNode((NAME[n.t] || n.t) + ' ' + n.label)); }` )
      ( `  document.getElementById('bOpen').disabled = !n; document.getElementById('bFocus').disabled = !n;` )
      ( `}` )
      ( `// ---- interaction: drag node, pan background, wheel zoom ----` )
      ( `var drag = null, pan = null, moved = false;` )
      ( `function nodeOf(t) { while (t && t !== svg) { if (t.__n) { return t.__n; } t = t.parentNode; } return null; }` )
      ( `svg.onmousedown = function (e) {` )
      ( `  var n = nodeOf(e.target); moved = false;` )
      ( `  if (n) { drag = {n: n, x: e.clientX, y: e.clientY, ox: n.x, oy: n.y}; } else { pan = {x: e.clientX, y: e.clientY, ox: tx, oy: ty}; }` )
      ( `  e.preventDefault();` )
      ( `};` )
      ( `document.onmousemove = function (e) {` )
      ( `  if (drag) { drag.n.x = drag.ox + (e.clientX - drag.x) / sc; drag.n.y = drag.oy + (e.clientY - drag.y) / sc; moved = true; place(); }` )
      ( `  else if (pan) { tx = pan.ox + e.clientX - pan.x; ty = pan.oy + e.clientY - pan.y; moved = true; place(); }` )
      ( `};` )
      ( `document.onmouseup = function (e) {` )
      ( `  if (!moved) { if (drag) { select(drag.n); } else if (pan) { select(null); } }` )
      ( `  drag = null; pan = null;` )
      ( `};` )
      ( `svg.ondblclick = function (e) { var n = nodeOf(e.target); if (n) { ev('NAV', n); } };` )
      ( `svg.addEventListener('wheel', function (e) {` )
      ( `  var f = e.deltaY < 0 ? 1.15 : 1 / 1.15, r = svg.getBoundingClientRect(), mx = e.clientX - r.left, my = e.clientY - r.top;` )
      ( `  tx = mx - (mx - tx) * f; ty = my - (my - ty) * f; sc *= f; place(); e.preventDefault();` )
      ( `});` )
      ( `document.getElementById('bOpen').onclick = function () { if (sel) { ev('NAV', sel); } };` )
      ( `document.getElementById('bFocus').onclick = function () { if (sel) { ev('FOCUS', sel); } };` )
      ( `document.getElementById('q').onkeydown = function (e) {` )
      ( `  if (e.keyCode !== 13) { return; }` )
      ( `  var q = this.value.toUpperCase();` )
      ( `  for (i = 0; i < nodes.length; i++) { if (q && nodes[i].label.toUpperCase().indexOf(q) >= 0) { select(nodes[i]); return; } }` )
      ( `};` )
      ( `window.onresize = function () { size(); };` )
      ( `// ---- start ----` )
      ( `if (!nodes.length) {` )
      ( `  document.getElementById('msg').appendChild(document.createTextNode(G.message || 'Enter an object and choose Show graph.'));` )
      ( `} else {` )
      ( `  var seen = {}, lg = '';` )
      ( `  for (i = 0; i < nodes.length; i++) { if (!seen[nodes[i].t]) { seen[nodes[i].t] = 1; lg += '<i style="background:' + (COL[nodes[i].t] || '#6b7280') + '"></i>' + (NAME[nodes[i].t] || nodes[i].t); } }` )
      ( `  document.getElementById('leg').innerHTML = lg + ' &nbsp;| pale = SAP standard | dashed = inferred';` )
      ( `  document.getElementById('info').appendChild(document.createTextNode(nodes.length + ' objects, ' + links.length + ' links' + (G.truncated ? ' (truncated at node limit)' : '')));` )
      ( `  layout(); build(); place();` )
      ( `}` )
      ( `</script></body></html>` )
    ).
    rv_html = concat_lines_of( table = lt_html sep = cl_abap_char_utilities=>newline ).
  ENDMETHOD.

ENDCLASS.

*----------------------------------------------------------------------*
* Events
*----------------------------------------------------------------------*
INITIALIZATION.
  c_type = 'Object type'.
  c_name = 'Name'.
  c_hops = 'Hops'.
  c_uses = 'Uses'.
  c_used = 'Used by'.
  c_cust = 'Z/Y objects only'.
  c_max  = 'Max nodes'.
  b_show = 'Show graph'.
  b_down = 'Download graph.json'.

  DATA(gt_types) = VALUE vrm_values(
    ( key = 'CLAS' text = 'Class' )
    ( key = 'INTF' text = 'Interface' )
    ( key = 'PROG' text = 'Program' )
    ( key = 'FUNC' text = 'Function module' )
    ( key = 'FUGR' text = 'Function group' )
    ( key = 'TABL' text = 'Table' )
    ( key = 'TRAN' text = 'Transaction' ) ).
  CALL FUNCTION 'VRM_SET_VALUES'
    EXPORTING
      id     = 'P_TYPE'
      values = gt_types
    EXCEPTIONS
      OTHERS = 1.

AT SELECTION-SCREEN OUTPUT.
  lcl_app=>pbo( ).

AT SELECTION-SCREEN.
  CASE sscrfields-ucomm.
    WHEN 'SHOW' OR 'ONLI'.
      lcl_app=>gv_force = abap_true.
    WHEN 'DOWN'.
      lcl_app=>download( ).
    WHEN 'REFR'.
      " input fields were just overwritten from the screen: restore the re-centered object
      IF lcl_app=>gv_pend_name IS NOT INITIAL.
        p_type = lcl_app=>gv_pend_type.
        p_name = lcl_app=>gv_pend_name.
        CLEAR: lcl_app=>gv_pend_type, lcl_app=>gv_pend_name.
      ENDIF.
  ENDCASE.

START-OF-SELECTION.
  " Nothing to list: F8 returns to the selection screen, where the graph is drawn.
  RETURN.
