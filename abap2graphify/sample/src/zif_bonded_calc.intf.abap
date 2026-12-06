INTERFACE zif_bonded_calc PUBLIC.
  METHODS calculate
    IMPORTING iv_matnr TYPE matnr
    RETURNING VALUE(rv_qty) TYPE menge_d.
ENDINTERFACE.
