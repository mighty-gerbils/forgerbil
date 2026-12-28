# make doc: the manual as a site, in build/doc. Everything here runs in Gerbil's build container (tools/).
.PHONY: doc doc-check image
doc:
	tools/doc/make.sh
# every link, command and setting that the manual names is there
doc-check: doc
	python3 -I tools/doc/check.py
image:
	tools/image.sh
