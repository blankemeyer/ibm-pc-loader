#!/bin/sh

bochs -n \
  'cpu: model=i386, reset_on_triple_fault=0' \
  'romimage: file=$BXSHARE/BIOS-bochs-legacy' \
  'boot: floppy' \
  'floppya: image=loader.img, status=inserted'
