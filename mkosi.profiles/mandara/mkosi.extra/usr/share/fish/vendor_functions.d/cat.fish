function cat --wraps=bat --wraps='bat -P --decorations never' --description 'alias cat=bat -P --decorations never'
  bat -P --decorations never $argv; 
end
