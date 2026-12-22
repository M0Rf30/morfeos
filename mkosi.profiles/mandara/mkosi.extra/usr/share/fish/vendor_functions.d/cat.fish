function cat --wraps=bat --description 'bat without decorations, or cat when bat is not installed'
    if command -q bat
        bat -P --decorations never $argv
    else
        command cat $argv
    end
end
