cleanup() {
    [ -z "$LOG_DIR" ] || rm -rf "$LOG_DIR"
    [ -z "$OUT_LINK" ] || rm -f "$OUT_LINK"
}
