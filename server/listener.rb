# frozen_string_literal: true

require 'socket'

module Spice
  # One connection runs one command, so there is nothing to multiplex.
  class Listener
    # A sandbox that vanishes without closing its connection (killed hard, the
    # host asleep) sends nothing, so without keepalive its command, often an
    # attached `up`, would run on forever with nobody watching. These settings
    # notice a dead peer in about a minute; a live but quiet client answers the
    # probes and is unaffected.
    KEEPALIVE_IDLE = 30
    KEEPALIVE_INTERVAL = 10
    KEEPALIVE_COUNT = 3

    def self.keepalive!(sock)
      sock.setsockopt(Socket::SOL_SOCKET, Socket::SO_KEEPALIVE, true)
      # Linux names; elsewhere the system defaults apply (about two hours).
      return unless defined?(Socket::TCP_KEEPIDLE)

      sock.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_KEEPIDLE, KEEPALIVE_IDLE)
      sock.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_KEEPINTVL, KEEPALIVE_INTERVAL)
      sock.setsockopt(Socket::IPPROTO_TCP, Socket::TCP_KEEPCNT, KEEPALIVE_COUNT)
    end

    def initialize(port: Config.stream_port, host: '0.0.0.0')
      @port = port
      @host = host
    end

    def start
      server = TCPServer.new(@host, @port)
      loop do
        sock = server.accept
        Thread.new(sock) do |s|
          s.sync = true
          Listener.keepalive!(s)
          Session.new(s).run
        end
      end
    end
  end
end
