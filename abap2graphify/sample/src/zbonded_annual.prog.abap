REPORT zbonded_annual.
INCLUDE zbonded_annual_top.
PARAMETERS p_year TYPE gjahr OBLIGATORY.

START-OF-SELECTION.
  PERFORM main.

FORM main.
  DATA(lo_settle) = NEW zcl_bonded_settlement( ).
  lo_settle->run( p_year ).
  SUBMIT zbonded_report_print AND RETURN.
ENDFORM.
