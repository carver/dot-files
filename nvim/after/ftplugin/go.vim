" Go: real tabs, displayed 4 wide. Neovim's own go ftplugin already sets
" noexpandtab; this only narrows the tab width (its default is 8).
setlocal noexpandtab tabstop=4 shiftwidth=4 softtabstop=4

" Code auto-wraps at 100; the global textwidth is 0, so prose filetypes never wrap
setlocal textwidth=100
