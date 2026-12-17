use strict; use DynaLoader;
my $lib = DynaLoader::dl_load_file($ARGV[0], 0) or die DynaLoader::dl_error();
my $sym = DynaLoader::dl_find_symbol($lib, "nowplaying_main") or die "symbol missing";
DynaLoader::dl_install_xsub("main::run", $sym);
run();
