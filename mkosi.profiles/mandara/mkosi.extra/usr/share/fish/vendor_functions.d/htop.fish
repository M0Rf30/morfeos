function htop --wraps=btop --description 'btop, or top when btop is not installed'
    if command -q btop
        btop $argv
    else
        command top $argv
    end
end
