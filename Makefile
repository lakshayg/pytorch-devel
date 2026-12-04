#!/usr/bin/env -S make --no-builtin-rules --warn-undefined-variables --makefile

CONTAINER_ROOT := /home/torchdev
MAKEFILE_ROOT  := $(realpath $(dir $(lastword $(MAKEFILE_LIST))))

.PHONY: info
info:
	@echo $(realpath $(MAKEFILE_LIST))

.PHONY: git
git: WORKTREE_MAIN := $(MAKEFILE_ROOT)/1
git:
	git rev-parse --is-inside-work-tree 2>&1 >/dev/null || git -C $(WORKTREE_MAIN) worktree repair $(CURDIR)

.PHONY: setup
setup:
	git clone --recursive https://github.com/pytorch/pytorch 1

.PHONY: torchdev
torchdev: torchdev/Dockerfile
	docker build --build-arg UID=$(shell id -u) --build-arg GID=$(shell id -g) --tag $@ $@

.PHONY: start
start: RELATIVE_CURDIR  := $(shell realpath --relative-to $(MAKEFILE_ROOT) $(CURDIR))
start: CONTAINER_CURDIR := $(shell realpath --canonicalize-missing "$(CONTAINER_ROOT)/$(RELATIVE_CURDIR)")
start: DOCKER_IMAGE     ?= torchdev
start: DOCKER_CONTAINER := docker_$(firstword $(shell echo -n "$(DOCKER_IMAGE)" | md5sum))
start:
	docker exec --workdir $(CONTAINER_CURDIR) -it $(DOCKER_CONTAINER) bash 2>/dev/null || \
	docker run --privileged --rm -it \
		--gpus all --ipc=host --ulimit memlock=-1 --ulimit stack=-1 \
		--volume $(MAKEFILE_ROOT):$(CONTAINER_ROOT) \
		--workdir $(CONTAINER_CURDIR) \
		--name $(DOCKER_CONTAINER) $(DOCKER_IMAGE)

#===================================================================================

export CC:=gcc
export CXX:=g++
export CFLAGS:=-Wfatal-errors
export CXXFLAGS:=-Wfatal-errors

export CCACHE_MAXSIZE    := 100G
export CCACHE_NOHASHDIR  := 1
export CCACHE_BASEDIR    := $(CURDIR)
export CCACHE_SLOPPINESS := pch_defines,time_macros

.venv: export CUDA_INDEX?=cu$(shell nvidia-smi --version | sed -n '/CUDA/s/[^0-9]//gp')
.venv: requirements.txt requirements-build.txt $(MAKEFILE_ROOT)/requirements.txt
	python -m venv $@
	$@/bin/pip config --site set global.extra-index-url https://download.pytorch.org/whl/nightly/$(CUDA_INDEX)
	$@/bin/pip install $(addprefix -r ,$^)

.PHONY: build-%
build-%: export SKBUILD_LOGGING_LEVEL?=INFO
build-%: export CMAKE_SUPPRESS_DEVELOPER_WARNINGS:=ON
build-%: export CMAKE_POLICY_VERSION_MINIMUM:=3.5
build-%: export CMAKE_CUDA_HOST_COMPILER:=$(CC)
build-%: export CMAKE_BUILD_TYPE?=Release
build-%: export CMAKE_GENERATOR?=Ninja
build-%: export CMAKE_PREFIX_PATH?=$(PWD)/.venv
# build-%: export CMAKE_COMPILE_WARNING_AS_ERROR:=ON
# Keep all intermediate files generated during cuda compilation
# build-%: export CMAKE_CUDA_FLAGS:=--keep

build-%: export USE_CUDNN?=0
build-%: export USE_NUMA?=0
build-%: export USE_XCCL:=OFF
build-%: export USE_MSLK?=0
build-%: export USE_MKLDNN?=0
build-%: export USE_FBGEMM?=0
build-%: export USE_NNPACK?=0
build-%: export USE_XNNPACK?=0
build-%: export USE_DISTRIBUTED?=0
build-%: export USE_FLASH_ATTENTION?=0
build-%: export USE_MEM_EFF_ATTENTION?=0
build-%: export USE_PRECOMPILED_HEADERS?=0
build-%: export TORCH_CUDA_ARCH_LIST?=$(shell nvidia-smi --query-gpu=compute_cap --format=csv,noheader | sort -uV | xargs | tr [:blank:] ';')
build-%: export BUILD_TEST?=0
build-%: export BUILD_BINARY?=0
build-%: export BUILD_FUNCTORCH?=1
build-%: export USE_FBGEMM_GENAI?=0
build-%: export USE_SYSTEM_NCCL?=1
build-%: export CMAKE_LINKER_TYPE?=LLD

build-aarch64: export USE_PRIORITIZED_TEXT_FOR_LD?=1
build-%: export USE_CMAKE_INSTRUMENTATION?=1
build-%: export USE_RELATIVE_PATHS?=1
build-%: export TORCH_NATIVE_AOT?=1

build-%: .venv
	ccache --zero-stats
	. .venv/bin/activate && spin develop
	ccache --show-stats

.PHONY: build
build: build-$(shell arch)

.PHONY: lint
lint: .venv
	. .venv/bin/activate && spin quickfix

.PHONY: clean
clean:
	git clean -fdx -e tags -e .venv -e .jj

.PHONY: tags
tags: TMPFILE:=$(shell mktemp --tmpdir rgconfig.XXXXXX)
tags:
	[ -f ".gitmodules" ] && rg -N '^\s*\bpath\b\s*=\s*' --replace '--glob=!/' .gitmodules > $(TMPFILE) || true
	RIPGREP_CONFIG_PATH=$(TMPFILE) rg --no-ignore -tc -tcpp -tcuda --files | ctags -L -
#===================================================================================

.PHONY: shell python
shell python: export TORCH_SHOW_CPP_STACKTRACES?=1
shell python: export TORCH_SYMBOLIZE_MODE?=$(word 1, fast dladdr addr2line)
# shell python: export CUDA_BINARY_LOADER_THREAD_COUNT?=8
# shell python: export CUDA_MODULE_LOADING?=$(word 1, LAZY EAGER)
# shell python: export CUDA_CACHE_DISABLE?=0

shell: export HISTFILE:=$(CONTAINER_ROOT)/cache/.torch_shell_history
shell:
	bash --rcfile .venv/bin/activate -i

python: .venv
	bash -c 'source .venv/bin/activate; python -i -c "import torch"'
