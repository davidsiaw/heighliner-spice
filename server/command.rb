# frozen_string_literal: true

require 'pty'
require 'io/console'

module Spice
  # One run of the real heighliner, on a pty.
  class Command
    PROGRAM = 'heighliner'

    # $0 is the program, $1 the directory, and the rest the arguments. Nothing
    # is interpolated, so nothing the client sent is ever parsed by the shell.
    SCRIPT = 'cd "$1" && shift && exec "$0" "$@"'

    # How long a stopped command gets to clean up before it is killed. heighliner
    # needs a few `docker kill`/`docker rm` calls to take down an attached
    # session's app and services, so this is generous; it only bounds the case
    # where something hangs.
    GRACE = 30

    attr_reader :reader, :writer, :pid

    def initialize(request, program: PROGRAM, grace: GRACE)
      @request = request
      @program = program
      @grace = grace
    end

    def start
      @reader, @writer, @pid = PTY.spawn(
        @request.env, '/bin/sh', '-c', SCRIPT,
        @program, @request.cwd, *@request.argv
      )

      # Raw for a non-terminal client, or its output arrives full of ^M.
      raw! unless @request.tty?
      resize(@request.rows, @request.cols)
      self
    end

    def write(bytes)
      @writer.write(bytes)
    rescue Errno::EIO, IOError
      nil
    end

    def end_input
      write("\x04")
    end

    def resize(rows, cols)
      rows = rows.to_i
      cols = cols.to_i
      return if rows <= 0 || cols <= 0

      @reader.winsize = [rows, cols]
    rescue StandardError
      nil
    end

    def stop
      terminate
      code = reap
      close
      code
    end

    private

    def raw!
      @reader.raw!
    rescue StandardError
      nil
    end

    # Only the program itself is signalled. Whatever it started in the same
    # process group is hung up by the kernel when the program exits, as the
    # session leader of the pty.
    def terminate(signal = 'TERM')
      Process.kill(signal, @pid)
    rescue Errno::ESRCH, RangeError
      nil
    end

    # Waits out the grace period, then kills: a command that never exits would
    # otherwise hold this session's thread, and its environment, forever.
    def reap
      status = wait_for_exit(@grace)
      unless status
        terminate('KILL')
        status = Process.waitpid2(@pid).last
      end
      exit_code(status)
    rescue Errno::ECHILD
      0
    end

    # The exit status, or nil if the command is still running after seconds.
    def wait_for_exit(seconds)
      deadline = Process.clock_gettime(Process::CLOCK_MONOTONIC) + seconds
      loop do
        pid, status = Process.waitpid2(@pid, Process::WNOHANG)
        return status if pid
        return nil if Process.clock_gettime(Process::CLOCK_MONOTONIC) >= deadline

        sleep 0.05
      end
    end

    def exit_code(status)
      status.exitstatus || (128 + status.termsig.to_i)
    end

    def close
      [@reader, @writer].each do |io|
        io.close
      rescue StandardError
        nil
      end
    end
  end
end
