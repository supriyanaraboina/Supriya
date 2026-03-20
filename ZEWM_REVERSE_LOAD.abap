*&---------------------------------------------------------------------*
*& Report  ZEWM_REVERSE_LOAD
*&---------------------------------------------------------------------*
*& Purpose: Reverse Loading of Handling Unit (HU) in SAP EWM
*& Similar to standard transaction /SCWM/LOAD
*&---------------------------------------------------------------------*

REPORT zewm_reverse_load.

TABLES: /scwm/hu,           " Handling Unit Master
        /scwm/humat,        " HU Material Data
        /scwm/ordim_o,      " Outbound Delivery Item
        /scwm/who,          " Warehouse Order
        /scwm/wholine.      " Warehouse Order Line

* Selection Screen
PARAMETERS:
  p_hu_id     TYPE /scwm/hu_id OBLIGATORY,
  p_lgnum     TYPE /scwm/lgnum OBLIGATORY,
  p_reason    TYPE /scwm/reverse_reason DEFAULT '01',
  p_test_run  AS CHECKBOX DEFAULT 'X'.

* Internal Tables & Work Areas
DATA:
  lt_hu_items    TYPE STANDARD TABLE OF /scwm/s_humat,
  ls_hu_items    LIKE LINE OF lt_hu_items,
  lt_who_items   TYPE STANDARD TABLE OF /scwm/s_who,
  ls_who_items   LIKE LINE OF lt_who_items,
  lt_return      TYPE STANDARD TABLE OF bapiret2,
  ls_return      LIKE LINE OF lt_return,
  lv_message     TYPE string,
  lv_count       TYPE i VALUE 0.

*&---------------------------------------------------------------------*
*& MAIN LOGIC
*&---------------------------------------------------------------------*

START-OF-SELECTION.

  PERFORM validate_input.
  PERFORM fetch_hu_details.
  PERFORM fetch_warehouse_orders.
  PERFORM reverse_load_hu.
  PERFORM display_results.

*&---------------------------------------------------------------------*
*& FORM validate_input
*&---------------------------------------------------------------------*
FORM validate_input.

  SELECT SINGLE hu_id FROM /scwm/hu
    WHERE hu_id = p_hu_id
      AND lgnum = p_lgnum
    INTO @DATA(lv_hu_check).

  IF sy-subrc NE 0.
    MESSAGE e398(00) WITH 'HU' p_hu_id 'does not exist in warehouse' p_lgnum.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& FORM fetch_hu_details
*&---------------------------------------------------------------------*
FORM fetch_hu_details.

  SELECT huitem, matid, matkey, quantity, uom
    FROM /scwm/humat
    INTO TABLE lt_hu_items
    WHERE hu_id = p_hu_id
      AND lgnum = p_lgnum.

  IF sy-subrc NE 0.
    MESSAGE i398(00) WITH 'No materials found in HU' p_hu_id.
  ELSE.
    WRITE: / 'HU Materials Fetched:', lt_hu_items[] OCCURS sy-dbcnt, 'records'.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& FORM fetch_warehouse_orders
*&---------------------------------------------------------------------*
FORM fetch_warehouse_orders.

  SELECT who_id, wholine, tanum, tapos, activity, status
    FROM /scwm/who
    INTO TABLE lt_who_items
    WHERE hu_id = p_hu_id
      AND lgnum = p_lgnum
      AND status IN ('A', 'B', 'C').  " Active, Partially completed, Completed

  IF sy-subrc NE 0.
    WRITE: / 'No active warehouse orders found for HU' p_hu_id.
  ELSE.
    WRITE: / 'Warehouse Orders Fetched:', lt_who_items[] OCCURS sy-dbcnt, 'records'.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& FORM reverse_load_hu
*&---------------------------------------------------------------------*
FORM reverse_load_hu.

  IF p_test_run EQ 'X'.
    WRITE: / 'TEST RUN MODE - No data will be committed'.
    SKIP.
  ENDIF.

  TRY.
    " Step 1: Clear HU Material Assignments
    LOOP AT lt_hu_items INTO ls_hu_items.
      PERFORM clear_hu_material USING ls_hu_items.
      lv_count = lv_count + 1.
    ENDLOOP.

    " Step 2: Cancel Warehouse Orders
    LOOP AT lt_who_items INTO ls_who_items.
      PERFORM cancel_warehouse_order USING ls_who_items.
    ENDLOOP.

    " Step 3: Update HU Status to Reversed
    PERFORM update_hu_status.

    " Step 4: Create Reverse Movement
    PERFORM create_reverse_movement.

    IF p_test_run NE 'X'.
      COMMIT WORK.
      MESSAGE s398(00) WITH 'HU' p_hu_id 'successfully reversed loaded' lv_count 'items'.
    ELSE.
      ROLLBACK WORK.
      MESSAGE i398(00) WITH 'Test run completed - no changes committed'.
    ENDIF.

  CATCH cx_root INTO DATA(lo_error).
    ROLLBACK WORK.
    lv_message = lo_error->get_text( ).
    MESSAGE e398(00) WITH 'Error during reverse load:' lv_message.
  ENDTRY.

ENDFORM.

*&---------------------------------------------------------------------*
*& FORM clear_hu_material
*&---------------------------------------------------------------------*
FORM clear_hu_material USING ps_hu_mat TYPE /scwm/s_humat.

  DELETE FROM /scwm/humat
    WHERE hu_id = p_hu_id
      AND lgnum = p_lgnum
      AND huitem = ps_hu_mat-huitem.

  IF sy-subrc EQ 0.
    WRITE: / 'Material item cleared from HU:' ps_hu_mat-huitem.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& FORM cancel_warehouse_order
*&---------------------------------------------------------------------*
FORM cancel_warehouse_order USING ps_who TYPE /scwm/s_who.

  UPDATE /scwm/who SET status = 'X', change_date = sy-datum, change_time = sy-uzeit
    WHERE who_id = ps_who-who_id
      AND lgnum = p_lgnum.

  IF sy-subrc EQ 0.
    WRITE: / 'Warehouse Order cancelled:' ps_who-who_id.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& FORM update_hu_status
*&---------------------------------------------------------------------*
FORM update_hu_status.

  UPDATE /scwm/hu SET hu_status = 'R',  " R = Reversed
                      change_date = sy-datum,
                      change_time = sy-uzeit
    WHERE hu_id = p_hu_id
      AND lgnum = p_lgnum.

  IF sy-subrc EQ 0.
    WRITE: / 'HU status updated to Reversed'.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& FORM create_reverse_movement
*&---------------------------------------------------------------------*
FORM create_reverse_movement.

  DATA: ls_movement TYPE /scwm/s_matmov.

  ls_movement-hu_id = p_hu_id.
  ls_movement-lgnum = p_lgnum.
  ls_movement-movetype = '900'.  " Reverse Movement Type
  ls_movement-reason = p_reason.
  ls_movement-mov_date = sy-datum.
  ls_movement-mov_time = sy-uzeit.

  INSERT INTO /scwm/matmov VALUES ls_movement.

  IF sy-subrc EQ 0.
    WRITE: / 'Reverse movement record created'.
  ENDIF.

ENDFORM.

*&---------------------------------------------------------------------*
*& FORM display_results
*&---------------------------------------------------------------------*
FORM display_results.

  SKIP.
  WRITE: / '=== Reverse Loading Summary ==='.
  WRITE: / 'HU ID:' p_hu_id.
  WRITE: / 'Warehouse:' p_lgnum.
  WRITE: / 'Total Items Processed:' lv_count.
  WRITE: / 'Reason Code:' p_reason.
  WRITE: / 'Test Mode:' p_test_run.

ENDFORM.