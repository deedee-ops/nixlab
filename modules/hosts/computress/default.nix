_: {
  hosts.computress = {
    deployHostname = "computress.internal";
    # wheel has passwordless sudo on this host
    interactiveSudo = false;
  };
}
