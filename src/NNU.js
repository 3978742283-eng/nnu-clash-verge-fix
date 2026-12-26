// NNU EasyConnect + Clash Verge Rev. Only this subscription's IPv4 fake-IP pool.
// Leave the default route intact. Never change campus destinations, DNS or policies.
function main(config, profileName) {
  var dns = config.dns || {};
  var tun = config.tun || {};
  if (dns.enable === false || dns["enhanced-mode"] !== "fake-ip" ||
      dns["fake-ip-range"] !== "198.18.0.1/16" || tun["auto-route"] === false) {
    return config;
  }
  var keys = ["route-address", "inet4-route-address", "inet6-route-address",
              "route-address-set", "route-exclude-address", "route-exclude-address-set",
              "inet4-route-exclude-address", "inet6-route-exclude-address"];
  for (var k = 0; k < keys.length; k++) {
    if (tun[keys[k]] && tun[keys[k]].length) return config;
  }
  function cidr(n, bits) {
    return "198.18." + Math.floor(n / 256) + "." + (n % 256) + "/" + bits;
  }
  // .1 is the TUN adapter, .2 its DNS peer, .3 the local broadcast.
  // Split each observed EasyConnect prefix in two to avoid metric ties.
  var routes = ["0.0.0.0/0", "198.18.0.2/32"];
  for (var n = 4, bits = 31; n < 65536; n *= 2, bits--) {
    routes.push(cidr(n, bits), cidr(n + n / 2, bits));
  }
  tun["route-address"] = routes;
  config.tun = tun;
  return config;
}
