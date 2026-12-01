-- Markdown/PlantUML preview (local module, see lua/mdpreview): one window per nvim session,
-- a tab per previewed file, live updates while the buffer is open, file watching after.
return {
  {
    dir = vim.fn.stdpath("config") .. "/lua/mdpreview",
    name = "mdpreview",
    cmd = { "MdPreview", "MdPreviewClose" },
    keys = {
      { "<leader>cp", "<cmd>MdPreview<cr>", ft = { "markdown", "plantuml" }, desc = "Preview in window" },
      { "<leader>cP", "<cmd>MdPreviewClose<cr>", ft = { "markdown", "plantuml" }, desc = "Close preview window" },
    },
    config = function()
      require("mdpreview").setup()
    end,
  },
}
