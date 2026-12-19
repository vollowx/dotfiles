local state = {
  ---@type InlineViewActivePreview?
  active = nil,
  ---@type InlineViewPlaceholder?
  placeholder = nil,
  ---@type vim.SystemObj?
  active_job = nil,
  ---@type uv.uv_timer_t?
  debounce_timer = nil,
  render_gen = 0,
  ---@type table<string, boolean?> nil = unknown, true = ready, false = missing
  renderer_ready = {},
  ---@type table<string, boolean>
  missing_warned = {},
  init_running = false,
  sync_pending = false,
}

return state
