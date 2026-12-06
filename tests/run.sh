#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
: "${SNACKS_PATH:?Set SNACKS_PATH to the snacks.nvim checkout}"
for suite in tests/smoke.lua tests/regression.lua tests/definitions.lua tests/search.lua tests/navigation.lua tests/stack_navigation.lua; do
  JJ_REVIEW_TEST="$suite" nvim --clean --headless '+lua local ok, err = pcall(dofile, vim.env.JJ_REVIEW_TEST); if not ok then print(err); vim.cmd("cquit 1") end' '+qa!'
done
