# frozen_string_literal: true

require 'socket'

RSpec.describe Spice::Listener do
  describe '.keepalive!' do
    it 'turns on keepalive, so a client that vanished without closing is noticed' do
      server = TCPServer.new('127.0.0.1', 0)
      client = TCPSocket.new('127.0.0.1', server.addr[1])
      sock = server.accept

      described_class.keepalive!(sock)

      expect(sock.getsockopt(Socket::SOL_SOCKET, Socket::SO_KEEPALIVE).bool).to be true
    ensure
      [client, sock, server].each { |io| io&.close }
    end

    it 'probes early enough that a dead client is reaped in about a minute, not hours' do
      skip 'per-socket keepalive timing is Linux-only' unless defined?(Socket::TCP_KEEPIDLE)

      server = TCPServer.new('127.0.0.1', 0)
      client = TCPSocket.new('127.0.0.1', server.addr[1])
      sock = server.accept

      described_class.keepalive!(sock)

      idle = sock.getsockopt(Socket::IPPROTO_TCP, Socket::TCP_KEEPIDLE).int
      interval = sock.getsockopt(Socket::IPPROTO_TCP, Socket::TCP_KEEPINTVL).int
      count = sock.getsockopt(Socket::IPPROTO_TCP, Socket::TCP_KEEPCNT).int
      expect(idle + (interval * count)).to be <= 90
    ensure
      [client, sock, server].each { |io| io&.close }
    end
  end
end
