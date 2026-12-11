call assert_equal('solarized', g:colors_name)
call assert_equal(0, &binary)
call assert_equal(0, &exrc)
call assert_equal(0, &modeline)
call assert_equal(1, &undofile)
call assert_false(exists('g:project_loaded'))
call assert_match('StripWhitespace', maparg(',ss', 'n'))

edit test.json
call assert_equal('json', &filetype)
call assert_equal(0, &endofline)
call setline(1, 'changed')
write
undo
write
edit test.md
call assert_equal('markdown', &filetype)
call assert_equal(1, &endofline)
write
edit modeline.txt
call assert_equal(4, &tabstop)

execute 'edit ' . fnameescape('$test ! % # | * name''s')
call setline(1, 'elevated')
normal ,W
let $MOCK_VIM_STATUS = '19'
try
    normal ,W
    call assert_report('expected privileged write failure')
catch /Privileged write failed (exit 19)/
endtry
if !empty(v:errors)
    call writefile(v:errors, $HOME . '/vim-errors')
    cquit
endif
qa!
