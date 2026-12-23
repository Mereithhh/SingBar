.PHONY: all install setup test preview bench
all:
	bash tools/build.sh
install: all
	bash tools/install.sh
setup:
	bash tools/setup.sh
test: all
	python3 -B Tests/distribution.py
	/usr/bin/ruby --disable-gems Tests/rules.rb
	/usr/bin/ruby --disable-gems Tests/portable.rb
	/usr/bin/ruby --disable-gems Tests/clash_sets.rb
	python3 -B Tests/clash_sets.py
	python3 -B Tests/installer.py
	python3 -B Tests/datagrams.py
	python3 -B Tests/monitor.py
	python3 -B Tests/tailnet.py
	bash Tests/replay.sh
preview: all
	bash Tests/preview.sh
bench:
	bash Tests/bench-ui.sh
