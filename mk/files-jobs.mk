# Files' jobs (files/jobs.vala): copy, move, move to the Trash, delete forever, rename
# and make a folder, each off the main loop with its progress, and the journal that
# undoes and redoes them; on hyppuccin's one Trash, tools/trash.vala (Notes and Home
# cleanup use it too). Their words borrow Common's (desktop/common.vala, in
# $(DESKTOP_BASE)). files-jobs-test checks them in a folder of its own, with its own HOME
# and XDG folders, so the Trash it fills and empties is a scratch one.
FILES_JOBS       = files/jobs.vala tools/trash.vala
FILES_JOBS_NEEDS = $(DESKTOP_BASE)
$(eval $(call checks,files-jobs-test,$(sort tests/files_jobs_test.vala $(FILES_JOBS) $(FILES_JOBS_NEEDS)),$(GLIB)))
