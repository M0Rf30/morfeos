# zoxide: `z <dir>` jumps to a frecent directory, `zi` picks one with fzf.
if status is-interactive
    zoxide init fish | source
end
