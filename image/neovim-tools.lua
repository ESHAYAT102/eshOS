-- Run by build-image.sh in a headless Neovim, after every plugin has loaded:
-- waits for the parsers and language tools the editor would otherwise download
-- on its first start. LazyVim starts installing them by itself; a second
-- request alongside would build into the same folders and fail.
require("lazy").load({ plugins = { "nvim-treesitter", "mason.nvim" } })

local treesitter = require("nvim-treesitter")
local parsers = LazyVim.opts("nvim-treesitter").ensure_installed
local function missing_parsers()
  local have = {}
  for _, name in ipairs(treesitter.get_installed("parsers")) do
    have[name] = true
  end
  return vim.tbl_filter(function(name) return not have[name] end, parsers)
end
vim.wait(420000, function() return #missing_parsers() == 0 end, 1000)
local left = missing_parsers()
if #left > 0 then
  treesitter.install(left):wait(420000)
end

local wanted = { "harper-ls", "lua-language-server", "shfmt" }
local registry = require("mason-registry")
registry.refresh()
for _, name in ipairs(wanted) do
  local tool = registry.get_package(name)
  if not (tool:is_installed() or tool:is_installing()) then
    tool:install()
  end
end
-- Until none is still downloading: one that failed is not waited for.
vim.wait(600000, function()
  for _, name in ipairs(wanted) do
    if registry.get_package(name):is_installing() then
      return false
    end
  end
  return true
end, 500)
