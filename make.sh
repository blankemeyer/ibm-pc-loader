#!/bin/sh

nasm -f bin stage-1.nasm && \
  nasm -f bin stage-2.nasm && \
  cat stage-1 stage-2 > loader.img && \
  truncate -cs 1440K loader.img
