return {
  {
    "mason-org/mason.nvim",
    -- stylua is installed as a system package.
    opts = function(_, opts)
      opts.ensure_installed = vim.tbl_filter(function(tool)
        return tool ~= "stylua"
      end, opts.ensure_installed or {})
    end,
  },
}
