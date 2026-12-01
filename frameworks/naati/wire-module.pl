#!/usr/bin/env perl
# Wires the compiled-in HttpArena Goose handler module (src/http/harena.goose)
# into naati at Docker build time, matching how nginx compiles ngx_http_httparena_module.c.
use strict;
use warnings;

sub patch_file {
    my ($path, $fn) = @_;
    open my $in, '<', $path or die "open $path: $!";
    local $/;
    my $s = <$in>;
    close $in;
    $fn->(\$s);
    open my $out, '>', $path or die "write $path: $!";
    print {$out} $s;
    close $out;
}

patch_file('src/conf/schema_table.goose', sub {
    my ($s) = @_;
    $$s =~ s{(Directive \{ name: "empty_gif",[^\n]+\n)}{$1    Directive { name: "httparena", flags: 0x08000001, mtype: 4, module: "http_core_module", handler: "http_httparena" },\n}
        or die "schema_table.goose hook failed";
});

patch_file('src/conf/http_mods.goose', sub {
    my ($s) = @_;
    $$s =~ s{("stub_status",)}{$1 "httparena",}
        or die "http_mods.goose hook failed";
});

patch_file('src/conf/http_conf.goose', sub {
    my ($s) = @_;
    $$s =~ s{(let HH_SCGI = 10;\n)}{$1let HH_HTTPARENA = 11;\n}
        or die "http_conf.goose hook failed";
});

patch_file('src/conf/http_extra.goose', sub {
    my ($s) = @_;
    $$s =~ s{(if name == "stub_status" \{ L\.handler = HH_STUB_STATUS; return true; \}\n)}{$1    if name == "httparena" { L.handler = HH_HTTPARENA; return true; }\n}
        or die "http_extra.goose hook failed";
});

patch_file('src/http/hmods.goose', sub {
    my ($s) = @_;
    $$s =~ s{(import http\.hmp4;\n)}{$1import http.harena;\n}
        or die "hmods.goose import failed";
    $$s =~ s{(if handler == HH_STUB_STATUS \{ return st_handler\(r\); \}\n)}{$1    if handler == HH_HTTPARENA { return arena_handler(r); }\n}
        or die "hmods.goose dispatch failed";
});

patch_file('src/upstream/uengine.goose', sub {
    my ($s) = @_;
    $$s =~ s{(import http\.hdav;\n)}{$1import http.harena;\n}
        or die "uengine.goose import failed";
    $$s =~ s{(let UM_SCGI = 7;[^\n]*\n)}{$1let UM_ARENA = 8;\n}
        or die "uengine.goose UM_ARENA failed";
    $$s =~ s{(UM_DAV => hc_locs\[u\.loc\]\.px\.u,)}{$1 UM_ARENA => hc_locs[u.loc].px.u,}
        or die "uengine.goose cfg arm failed";
    $$s =~ s{(UM_DAV => false,)}{$1 UM_ARENA => false,}
        or die "uengine.goose unbuffered arm failed";
    $$s =~ s{(if k == UM_DAV \{ dav_put_finish\(idx, ui\); return true; \}\n)}{$1    if k == UM_ARENA { arena_post_finish(idx, ui); return true; }\n}
        or die "uengine.goose finish arm failed";
});

print "Wired httparena module into naati cleanly.\n";
