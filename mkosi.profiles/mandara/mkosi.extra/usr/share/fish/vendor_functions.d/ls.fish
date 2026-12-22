function ls --wraps=eza --description 'eza, or ls when eza is not installed'
    if command -q eza
        eza $argv
    else
        command ls --color=auto $argv
    end
end
