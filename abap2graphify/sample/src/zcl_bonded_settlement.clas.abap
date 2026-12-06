CLASS zcl_bonded_settlement DEFINITION PUBLIC CREATE PUBLIC.
  PUBLIC SECTION.
    INTERFACES zif_bonded_calc.
    METHODS run IMPORTING iv_year TYPE gjahr.
  PRIVATE SECTION.
    METHODS read_stock RETURNING VALUE(rt_stock) TYPE ztt_bonded_stock.
    METHODS post_result IMPORTING it_stock TYPE ztt_bonded_stock.
ENDCLASS.

CLASS zcl_bonded_settlement IMPLEMENTATION.
  METHOD run.
    DATA(lt_stock) = read_stock( ).
    post_result( lt_stock ).
    DATA(lo_log) = NEW zcl_app_log( ).
    lo_log->add_message( 'Settlement done' ).
  ENDMETHOD.
  METHOD read_stock.
    SELECT * FROM zbonded_stock INTO TABLE @rt_stock WHERE gjahr = @sy-datum(4).
  ENDMETHOD.
  METHOD post_result.
    CALL FUNCTION 'Z_BONDED_POST'
      EXPORTING it_stock = it_stock.
    MODIFY zbonded_result FROM TABLE @it_stock.
  ENDMETHOD.
  METHOD zif_bonded_calc~calculate.
    rv_qty = 0.
  ENDMETHOD.
ENDCLASS.
