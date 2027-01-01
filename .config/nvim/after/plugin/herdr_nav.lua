-- Editor side of vim-herdr-navigation (herdr plugin, SHA-pinned install).
-- Sourced from the installed plugin so it never drifts from the herdr side;
-- silently no-ops on machines without herdr. Outside herdr it falls back to
-- tmux ($TMUX) or plain wincmd, so it is safe to load unconditionally and
-- it replaces LazyVim's default <C-h/j/k/l> window maps with aware ones.
--
-- herdr moved its installs: 0.9 uses github-installations/<plugin>/<n>/checkout,
-- older versions github/<plugin>. The old path alone matched nothing on 0.9 and
-- this file did nothing, silently. Newest layout first.
local root = vim.fn.expand("~/.config/herdr/plugins")
for _, pattern in ipairs({
  "/github-installations/vim-herdr-navigation-*/*/checkout/editor/nvim.lua",
  "/github/vim-herdr-navigation-*/editor/nvim.lua",
}) do
  local matches = vim.fn.glob(root .. pattern, false, true)
  if #matches > 0 then
    dofile(matches[#matches])
    break
  end
end
