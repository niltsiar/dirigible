#!/usr/bin/perl
# Print the shell text of stdin in plain words, so git-guardrails.sh can match a git command with a
# simple pattern. Each word loses its quote marks, and each space or operator inside a word becomes _,
# so a quoted message is one word and never reads as an option. In each command:
# - the global options of git go, with their values (git -C "/a b" --no-pager reset reads as git reset);
# - the redirects move to the end; a comment, a copy of a descriptor (2>&1), and the body of a heredoc go.
#   The marker and the end line of a heredoc stay;
# - the operators ; & | && || ( ) < > and each new line stay.
# A form feed comes before each text that is a list of commands of its own: $(...), <(...), a backtick pair, the
# string of sh -c, eval, and trap, and the heredoc or the here-string of a shell, also behind a pipe.
# Misses: a case pattern inside $(...), a script file, an alias, a command or an option from a variable, a
# substitution, or a brace expansion, a \x escape in $'...', text that echo pipes into a shell, a heredoc after
# a group in ( ) or { }, env -S, "$BASH" -c, and a call from another interpreter.
# git-guardrails.test.sh tests it.
use strict;
use warnings;
no warnings 'recursion';

my @texts;
my %endless;
# The heredoc bodies of the present substitution. In sh -c "$(cat <<EOF ...)" they are commands.
my $bodies = '';
my $shell = qr{^(?:\S*/)?(?:ba|z|da|k)?sh$};
my $git_value = qr/^(?:-[Cc]|--(?:git-dir|work-tree|namespace|config-env|attr-source|super-prefix))$/;
my $shell_value = qr/^(?:[-+][a-zA-Z]*[oO]|--rcfile|--init-file)$/;
my $prefix = qr/^(?:\w+=.*|!|\{|if|then|do|else|elif|while|until|time|command|builtin)$/;
my $ticked = qr/`((?:[^`\\]|\\.)*+)(?:`|\z)/s;

# plain <text>: the text as a part of one word.
sub plain {
    my $part = shift;
    $part =~ s/[\s;&|<>()'"`\\]/_/g;
    return $part;
}

# command <words>: the words of one simple command as plain text. A word is [<plain text>, <raw text>]. A
# redirect is [<sign>, '', 1], and its target is the next word. A heredoc marker is ['<<' and its tag, '', 1].
sub command {
    my (@words, @out, @redirects, $here);
    while (my $word = shift @_) {
        if (!$word->[2]) { push @words, $word; next }
        push @redirects, $word->[0];
        next if $word->[0] =~ /^<<[^<]/ || !@_ || $_[0][2];
        $here = $_[0][1] if $word->[0] eq '<<<';
        push @redirects, shift(@_)->[0];
    }
    my $at_start = 1;
    while (my $word = shift @words) {
        push @out, $word->[0];
        if ($word->[0] =~ m{^(?:\S*/)?git$}) {
            $out[-1] = 'git';
            while (@words && $words[0][0] =~ /^-/) {
                my $option = shift @words;
                shift @words if $option->[0] =~ $git_value;
            }
        } elsif ($at_start && $word->[0] =~ /^(?:eval|trap)$/) {
            run(join ' ', map { $_->[1] } @words);
        } elsif ($word->[0] =~ $shell) {
            my ($at, $string) = (0, 0);
            while ($at < @words && $words[$at][0] =~ /^[-+]/) {
                $string = 1 if $words[$at][0] =~ /^-[a-zA-Z]*c/;
                $at += $words[$at][0] =~ $shell_value ? 2 : 1;
            }
            run($words[$at][1]) if $string && $at < @words;
            run($here) if defined $here;
            undef $here;
        }
        $at_start &&= $word->[0] =~ $prefix;
    }
    return join ' ', @out, @redirects;
}

# run <text>: read a text that is a list of commands of its own. Each level reads its text again, so a
# text with too many levels ends with an error, and the hook blocks it.
our $level = 0;
sub run {
    my $text = shift;
    local $level = $level + 1;
    die "shell-words.pl: over 50 levels of sh -c, eval, or backticks\n" if $level > 50;
    my $slot = push @texts, '';
    $texts[$slot - 1] = parse(\$text, 0);
}

# substitution <reference to the text>: read the text from its position to the ) as a list of its own.
sub substitution {
    my $slot = push @texts, '';
    $texts[$slot - 1] = parse(shift, 1);
}

# ticks <text>: read the text of a backtick pair.
sub ticks {
    (my $text = shift) =~ s/\\([\\`\$])/$1/g;
    run($text);
}

# parse <reference to the text> <nested>: the plain text from the position of the text on, to its end or, when
# nested, to the ) that closes it.
sub parse {
    my ($s, $nested) = @_;
    my ($out, $depth, $pipe, $open_brace, @words, @heredocs, %shell_pipe) = ('', 0, 0, 0);
    my ($plain, $raw);
    my $add = sub { $plain = ($plain // '') . plain($_[0]); $raw = ($raw // '') . ($_[1] // $_[0]) };
    my $word = sub { push @words, [$plain eq '' ? '_' : $plain, $raw] if defined $plain; undef $plain; undef $raw };
    my $end = sub {
        $word->();
        $shell_pipe{$pipe} = 1 if grep { $_->[0] =~ $shell } @words;
        $pipe++ if $_[0] ne ' | ';
        $out .= command(@words) . $_[0];
        @words = ();
    };
    # A substitution is one part of the word around it.
    my $nest = sub {
        my $outer = $bodies;
        $bodies = '';
        substitution($s);
        $add->('$_', $bodies eq '' ? '$_' : "\n$bodies\n");
        $bodies = $outer . $bodies;
    };
    # A descriptor number before a redirect is no word.
    my $redirect = sub { undef $plain, undef $raw if defined $raw && $raw =~ /^\d+$/; $word->() };
    # quoted <close> <single>: read up to the " or the } that closes. A ' is a quote only in a ${ } outside "".
    my $quoted;
    $quoted = sub {
        my ($close, $single) = @_;
        while (pos($$s) < length $$s) {
            if ($$s =~ /\G\Q$close\E/gc) { return 1 }
            elsif ($single && $$s =~ /\G'([^']*)'/gc) { $add->($1) }
            elsif ($$s =~ /\G([^"'\\\$`}]+)/gc) { $add->($1) }
            elsif ($$s =~ /\G\\\n/gc) { }
            elsif ($$s =~ /\G\\(["\\\$`}])/gc) { $add->($1) }
            elsif ($$s =~ /\G\$\(/gc) { $nest->() }
            elsif ($$s =~ /\G\$\{/gc) { $quoted->('}', $single) }
            elsif ($$s =~ /\G$ticked/gc) { ticks($1); $add->('$_') }
            elsif ($close eq '}' && $$s =~ /\G"/gc) { $quoted->('"', 0) }
            elsif ($$s =~ /\G(.)/gcs) { $add->($1) }
        }
        return 0;
    };
    pos($$s) //= 0;
    while (pos($$s) < length $$s) {
        if ($$s =~ /\G\\\n/gc) {
        } elsif ($$s =~ /\G[ \t\r]+/gc) {
            $word->();
        } elsif ($$s =~ /\G\n/gc) {
            $end->("\n");
            for my $heredoc (splice @heredocs) {
                my ($dash, $tag, $literal, $of_pipe) = @$heredoc;
                my $tabs = $dash ? '\t*' : '';
                my $close = $nested ? '(?:\n|\z|(?=\)))' : '(?:\n|\z)';
                # With no end line, the lines that follow are read as commands.
                next if $endless{$tag};
                if ($$s !~ /\G(.*?)^$tabs\Q$tag\E$close/gcms) {
                    $endless{$tag} = 1;
                    next;
                }
                my $text = $1;
                $out .= plain($tag) . "\n";
                $bodies .= $text;
                if ($shell_pipe{$of_pipe}) {
                    run($text);
                } elsif (!$literal) {
                    while ($text =~ /\\.|(\$\()|$ticked/gcs) {
                        if (defined $1) { substitution(\$text) }
                        elsif (defined $2) { ticks($2) }
                    }
                }
            }
        } elsif (!defined $plain && $$s =~ /\G#[^\n]*/gc) {
        } elsif ($$s =~ /\G'([^']*)(?:'|\z)/gc) {
            $add->($1);
        } elsif ($$s =~ /\G\$'((?:[^'\\]|\\.)*+)(?:'|\z)/gcs) {
            $add->($1);
        } elsif ($$s =~ /\G\$?"/gc) {
            $add->('');
            $quoted->('"', 0);
        } elsif (!$open_brace && $$s =~ /\G\$\{/gc) {
            my @before = (pos($$s), $plain, $raw);
            $add->('$');
            # With no }, the text after it is read as commands.
            if (!$quoted->('}', 1)) {
                (pos($$s), $plain, $raw) = @before;
                $open_brace = 1;
            }
        } elsif ($$s =~ /\G\$\[[^\]`(]*\]/gc || (!defined $plain && $$s =~ /\G\(\((?:[^()`]++|(?<!\$)\([^()`]*\))*+\)\)/gc)) {
            $add->('_');
        } elsif ($$s =~ /\G(?:\$|(?<![<>])[<>])\(/gc) {
            $nest->();
        } elsif ($$s =~ /\G$ticked/gc) {
            ticks($1);
            $add->('$_');
        } elsif ($$s =~ /\G\\(.)/gcs) {
            $add->($1);
        } elsif ($$s =~ /\G<<</gc) {
            $redirect->();
            push @words, ['<<<', '', 1];
        } elsif ($$s =~ /\G<<(-?)[ \t]*((?:'[^'\n]*'|"[^"\n]*"|\\.|[^\s;&|<>()'"\\])+)/gc) {
            my ($dash, $tag) = ($1, $2);
            my $literal = $tag =~ s/['"\\]//g;
            $redirect->();
            push @heredocs, [$dash, $tag, $literal, $pipe];
            push @words, ['<<' . plain($tag), '', 1];
        } elsif ($$s =~ /\G[<>]&[ \t]*(?:\d+-?|-)/gc) {
            $redirect->();
        } elsif ($$s =~ /\G(?:&>>?|>>|>\||<>|>&|<&|>|<)/gc) {
            my $sign = $& =~ />/ ? '>' : '<';
            $redirect->();
            push @words, [$sign, '', 1];
        } elsif ($$s =~ /\G(&&|\|\||\|&|[;&|])/gc) {
            $end->($1 eq '|&' ? ' | ' : " $1 ");
        } elsif ($$s =~ /\G\(/gc) {
            $depth++;
            $end->(' ( ');
        } elsif ($$s =~ /\G\)/gc) {
            last if $nested && !$depth;
            $depth-- if $depth;
            $end->(' ) ');
        } elsif ($$s =~ /\G([^\s\\'"`\$;&|<>()]+|.)/gcs) {
            $add->($1);
        }
    }
    $end->('');
    return $out;
}

local $/;
my $text = <STDIN> // '';
my $main = parse(\$text, 0);
print join "\n\f\n", $main, @texts;
