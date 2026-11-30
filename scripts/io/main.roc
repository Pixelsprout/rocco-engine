## The effects that lib.Driver needs, on basic-cli. scripts/lib/ stays free of
## the platform, so tools.roc and the check apps in examples/<game>/checks/
## share this package instead.
package
	[BridgeIo]
	{
		lib: "../lib/main.roc",
		pf: platform "https://github.com/roc-lang/basic-cli/releases/download/0.28.1/7brgwR8YUqfeGrkdfF1V4GPPN7DnP7ftqub9KcrTEZtr.tar.zst",
	}
