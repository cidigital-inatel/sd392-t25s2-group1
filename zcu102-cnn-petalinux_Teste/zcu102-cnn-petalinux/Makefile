SHELL := /usr/bin/env bash

.PHONY: help check project config build package verify tftp qemu qemu-sd dts app all
help:
	@echo "Alvos: check project config build package verify tftp qemu qemu-sd dts app all"
check:
	./scripts/00_check_env.sh
project:
	./scripts/01_create_project.sh
config:
	./scripts/02_configure.sh
build:
	./scripts/03_build.sh
package:
	./scripts/04_package.sh
verify:
	./scripts/05_verify_wic.sh
tftp:
	./scripts/06_tftp_setup.sh
qemu:
	./scripts/07_qemu.sh uboot
qemu-sd:
	./scripts/07_qemu.sh kernel
dts:
	./scripts/08_dump_dts.sh
app:
	./scripts/09_build_app.sh
all: project build package verify
