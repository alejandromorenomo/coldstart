SWIFT_ENV := CLANG_MODULE_CACHE_PATH=/tmp/swift-module-cache

.PHONY: build test bundle install setup doctor hardware clean

build:
	$(SWIFT_ENV) swift build -c release --disable-sandbox

test:
	$(SWIFT_ENV) swift test --disable-sandbox

bundle: build
	bash scripts/bundle-app.sh

install: test bundle

setup:
	$(HOME)/.coldstart/bin/coldstart setup

doctor:
	$(HOME)/.coldstart/bin/coldstart doctor

hardware:
	$(HOME)/.coldstart/bin/coldstart hardware

clean:
	swift package clean
