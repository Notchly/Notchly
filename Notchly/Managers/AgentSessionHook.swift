/// Both integrations consume JSON on stdin. Write only the source, status,
/// and opaque session ID. No prompt, command line, path, or response is logged.
enum AgentSessionHook: String {
    case claude, cursor

    var script: String {
        #"""
        #!/usr/bin/perl
        use strict;
        use warnings;
        use JSON::PP;
        use File::Path qw(make_path);

        my $source = '\#(rawValue)';
        my $action = shift // '';
        my $input = eval { local $/; decode_json(<STDIN>) };
        exit 0 unless ref($input) eq 'HASH';
        # Cursor's sessionEnd can identify the conversation by session_id.
        my $session = $source eq 'cursor' ? ($input->{conversation_id} // $input->{session_id}) : $input->{session_id};
        $session //= '';
        exit 0 if ref($session) || length($session) > 256;
        if ($source eq 'cursor') {
            # Cursor's generation ID can change within one turn. Pair a prompt
            # with its stop by conversation instead.
            print "{\"continue\":true}\n" if $action eq 'started';
            my $status = $input->{status} // '';
            if ($action eq 'completed') {
                $action = 'cancelled' if $status eq 'aborted';
                $action = 'failed' if $status eq 'error';
            }
        } elsif ($action eq 'approved') {
            my $event = $input->{hook_event_name} // '';
            my %types = (UserPromptSubmit => 'started', SessionEnd => 'clear', Interrupt => 'cancelled');
            $action = $types{$event} // 'progress';
        }
        $action = 'access_request' if $action eq 'approval';
        exit 0 unless $action =~ /\A(started|completed|failed|cancelled|progress|waiting|clear|access_request)\z/;
        umask 0077;
        my $dir = "$ENV{HOME}/Library/Application Support/Notchly";
        make_path($dir);
        open my $out, '>>', "$dir/agent-events.jsonl" or die $!;
        print $out encode_json({source => $source, type => $action, sessionID => "$session"}), "\n";
        """#
    }
}
