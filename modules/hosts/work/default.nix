_: {
  hosts.work.container = {
    host = "liadtop";
    # outside the corporate ranges (10/8, 192.168.7/24, 192.168.222/24) and the home ones
    hostAddress = "172.30.255.1";
    localAddress = "172.30.255.2";
    # above nspawn's "pick" range (0x00080000-0x6FFF0000)
    idBase = 1879048192; # 0x70000000
  };
}
