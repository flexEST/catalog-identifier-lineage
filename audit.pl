#!/usr/bin/env perl
use v5.20;
use strict;
use warnings;
use JSON::PP ();

my $MAX_FILE = 2 * 1024 * 1024;
my $json = JSON::PP->new->utf8->canonical->pretty;

sub invalid { die "$_[0]\n"; }
sub identifier {
    my ($x, $label) = @_;
    invalid("$label must be an identifier") unless defined $x && !ref($x) && $x =~ /\A[A-Za-z][A-Za-z0-9_.-]{0,47}\z/;
    return $x;
}
sub day {
    my ($x, $label) = @_;
    invalid("$label must be a Gregorian date YYYY-MM-DD")
      unless defined $x && !ref($x) && $x =~ /\A([0-9]{4})-([0-9]{2})-([0-9]{2})\z/;
    my ($y, $m, $d) = ($1 + 0, $2 + 0, $3 + 0);
    my @days = (0, 31, 28 + (($y % 400 == 0 || ($y % 4 == 0 && $y % 100 != 0)) ? 1 : 0), 31, 30, 31, 30, 31, 31, 30, 31, 30, 31);
    invalid("$label is not a Gregorian date") unless $y && $m >= 1 && $m <= 12 && $d >= 1 && $d <= $days[$m];
    return $x;
}
sub obj {
    my ($o,$label,@keys) = @_;
    invalid("$label must be an object") unless ref($o) eq 'HASH';
    my %known = map { $_ => 1 } @keys;
    for my $k (sort keys %$o) {
        invalid("$label has an unrecognized field") unless $known{$k};
    }
}
sub list {
    my ($x, $limit, $label) = @_;
    invalid("$label must be an array of at most $limit entries") unless ref($x) eq 'ARRAY' && @$x <= $limit;
    return @$x;
}
sub read_input {
    my ($path) = @_;
    open my $fh, '<:raw', $path or invalid('cannot open input');
    my $b = '';
    while (1) {
        my $read = read $fh, $b, 65536, length($b);
        invalid('cannot read input') unless defined $read;
        last unless $read;
        invalid('input exceeds 2 MiB') if length($b) > $MAX_FILE;
    }
    close $fh or invalid('cannot close input');
    my $value = eval { $json->decode($b) };
    invalid('invalid UTF-8 JSON') if $@;
    return $value;
}
sub audit {
    my ($input) = @_;
    obj($input, 'input', qw(as_of products routes queries));
    my $asof = day($input->{as_of}, 'as_of');
    my (%product, %routes, %routeid, %seen_query);
    for my $p (list($input->{products}, 2000, 'products')) {
        obj($p, 'product', qw(id introduced retired));
        my $id = identifier($p->{id}, 'product id');
        invalid("duplicate product $id") if exists $product{$id};
        my $start = day($p->{introduced}, 'introduced');
        my $end = defined $p->{retired} ? day($p->{retired}, 'retired') : undef;
        invalid("nonpositive sellable interval for $id") if defined $end && $end le $start;
        $product{$id} = [$start, $end];
    }
    my %source;
    for my $r (list($input->{routes}, 1000, 'routes')) {
        obj($r, 'route', qw(id from to start end));
        my $id = identifier($r->{id}, 'route id');
        invalid("duplicate route $id") if $routeid{$id}++;
        my $from = identifier($r->{from}, 'route from');
        my $to = identifier($r->{to}, 'route to');
        my $start = day($r->{start}, 'route start');
        my $end = defined $r->{end} ? day($r->{end}, 'route end') : undef;
        invalid("nonpositive route interval for $id") if defined $end && $end le $start;
        $source{$from} = 1;
        push @{$routes{$from}}, { id => $id, to => $to }
          if $asof ge $start && (!defined($end) || $asof lt $end);
    }
    my @queries = map { identifier($_, 'query id') } list($input->{queries}, 100, 'queries');
    invalid('queries must not be empty') unless @queries;
    my (%counts, @results);
    for my $q (@queries) {
        invalid("duplicate query $q") if $seen_query{$q}++;
    }
    for my $q (sort @queries) {
        my ($id, @path, @via, %seen) = ($q);
        my $r = { query => $q, path => \@path, route_ids => \@via };
        while (1) {
            push @path, $id;
            if (exists $seen{$id}) {
                my $start = $seen{$id};
                my $last = $#path;
                $r->{cycle} = [@path[$start..$last]];
                $r->{status} = 'cycle';
                last;
            }
            $seen{$id} = $#path;
            my $p = $product{$id};
            my @active = sort { $a->{id} cmp $b->{id} } @{$routes{$id} // []};
            my $sellable = $p && $asof ge $p->[0] && (!defined($p->[1]) || $asof lt $p->[1]);
            if (@active > 1 || ($sellable && @active)) {
                $r->{status} = @active > 1 ? 'overlapping_routes' : 'sellable_with_route';
                $r->{active_routes} = \@active;
                last;
            }
            if ($sellable) {
                $r->{status} = 'resolved';
                $r->{sellable_id} = $id;
                last;
            }
            if ($p && $asof lt $p->[0]) {
                $r->{status} = 'not_yet_introduced';
                last;
            }
            if (!@active) {
                $r->{status} = $p ? 'retired_without_replacement' :
                    $source{$id} ? 'alias_not_effective' : 'unknown_identifier';
                last;
            }
            push @via, $active[0]{id};
            $id = $active[0]{to};
        }
        $counts{$r->{status}}++;
        push @results, $r;
    }
    return { as_of => $asof, counts => \%counts, results => \@results };
}

my $strict = 0;
if (@ARGV && $ARGV[-1] eq '--strict') { $strict = 1; pop @ARGV; }
if (@ARGV != 1 || $ARGV[0] =~ /\A--/) {
    print STDERR "Usage: perl audit.pl INPUT.json [--strict]\n";
    exit 2;
}
my $result = eval { audit(read_input($ARGV[0])) };
if ($@) {
    print STDERR $@;
    exit 2;
}
binmode STDOUT, ':raw';
print $json->encode($result);
exit($strict && ($result->{counts}{resolved} // 0) != scalar(@{$result->{results}}) ? 1 : 0);
