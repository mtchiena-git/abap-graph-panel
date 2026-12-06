FUNCTION z_bonded_post.
  DATA(lo_log) = NEW zcl_app_log( ).
  lo_log->add_message( 'posting' ).
  UPDATE zbonded_result SET status = 'X' WHERE gjahr = '2026'.
  PERFORM write_audit.
ENDFUNCTION.
