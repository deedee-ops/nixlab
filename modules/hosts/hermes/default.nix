_: {
  hosts.hermes = {
    deployHostname = "hermes.internal";
    # wheel has passwordless sudo on this host
    interactiveSudo = false;
  };
}
