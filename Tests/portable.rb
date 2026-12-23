# frozen_string_literal: true
require 'tmpdir'
require 'stringio'
require_relative '../tools/sync'
File.umask(0077)
core = ENV.fetch('SINGBOX_BIN') { File.join(ENV.fetch('SINGBAR_BUILD','build'),'SingBar.app/Contents/Helpers/SingBarCore') }
core = File.expand_path(core)
abort 'Build SingBar first' unless File.executable?(core)

def verify(sub,input,mode='auto')
  original,$stdout = $stdout,StringIO.new
  sub.snapshot(link:input,mode:mode)
  path = File.join(sub.instance_variable_get(:@root),$stdout.string.strip)
  %w[profile meta source].map do |name|
    file = File.join(path,name+'.json')
    raise 'file permissions' unless (File.stat(file).mode & 0777) == 0600
    JSON.parse(File.read(file))
  end
ensure
  $stdout = original
end

def reject(body)
  Portable.new(body,false).parse
  abort 'invalid input accepted'
rescue SyncError => error
  raise if error.message.include?('redaction-value')
end

uuid = '12345678-1234-4123-8123-1234567890ab'
vm = {'add'=>'192.0.2.5','id'=>uuid,'port'=>'443','ps'=>'VM','tls'=>'tls','sni'=>'example.com',
      'net'=>'grpc','path'=>'stage','aid'=>0}
links = [
  "ss://#{Base64.urlsafe_encode64('aes-128-gcm:example',padding:false)}@192.0.2.2:8388#SS",
  "vless://#{uuid}@192.0.2.3:443?encryption=none&security=tls&sni=example.com&type=ws&path=%2Ftest&host=example.org#VL",
  'trojan://p%40ss@192.0.2.4:443?security=tls&sni=example.com#TR',
  "vmess://#{Base64.strict_encode64(JSON.generate(vm))}",
  "tuic://#{uuid}:example@192.0.2.6:443?alpn=h3&congestion_control=bbr#TU",
  'hy2://example@192.0.2.7:443?sni=example.org#HY'
]
Dir.mktmpdir('portable-',ENV.fetch('SINGBAR_TMP',Dir.tmpdir)) do |root|
  sub = Subscription.new(root,core)
  ['0.0.0.0','127.0.0.1','192.168.1.1','10.0.0.1','169.254.169.254','::1','::ffff:127.0.0.1','fc00::1','fe80::2'].each do |bad|
    raise if sub.public_address?(bad)
  end
  raise unless sub.public_address?('1.1.1.1') && sub.public_address?('2606:4700:4700::1111')
  text = links.join("\n")
  [text,Base64.strict_encode64(text)].each do |fixture|
    cfg,meta,source = verify(sub,fixture)
    raise unless meta['local'] && meta['nodeCount']==6 && source=={'mode'=>'local'}
    raise unless meta['generatedGroup'] && meta['generatedRoute']
    obs = cfg['outbounds']
    raise unless obs[1..6].map { |o| o['type'] }.sort == Portable::PROTOCOLS.sort
    raise unless obs[3]['password']=='p@ss' && obs[2].dig('transport','path')=='/test'
    raise unless obs[4].dig('transport','service_name')=='stage'
    raise unless cfg.dig('route','rules').last['ip_is_private']
  end
  puts '6 link protocols, Base64, WS, gRPC, redacted local source and public IP checks OK'
  yaml = <<~YAML
    proxies:
      - {name: One, type: ss, server: 192.0.2.10, port: 8000, cipher: aes-128-gcm, password: example}
      - {name: Two, type: trojan, server: 192.0.2.11, port: 443, password: example, sni: example.org}
    proxy-groups:
      - {name: Choice, type: select, proxies: [Auto, One, Two]}
      - {name: Auto, type: url-test, proxies: [One, Two], interval: 300}
      - {name: Ordered, type: fallback, proxies: [One, Two]}
    rules:
      - DOMAIN,example.org,DIRECT
      - DOMAIN-SUFFIX,example.net,Ordered
      - DOMAIN-KEYWORD,ads,REJECT
      - IP-CIDR,10.0.0.0/8,DIRECT,no-resolve
      - MATCH,Choice
  YAML
  cfg,meta = verify(sub,yaml)
  raise unless meta['format']=='Clash' && meta['primary']=='Choice' && meta['ruleCount']==5
  raise if meta['generatedGroup'] || meta['generatedRoute']
  auto_only = yaml.lines.reject { |line| line.include?('type: select') }.join.sub('MATCH,Choice','MATCH,Ordered')
  _,added = verify(sub,auto_only)
  raise unless added['generatedGroup'] && !added['generatedRoute'] && added['groups'].size == 3
  raise unless cfg['route']['rules'].last(4).map { |r| r['outbound'] || r['action'] }==%w[DIRECT Ordered reject DIRECT]
  native = {'outbounds'=>cfg['outbounds'],'route'=>{'rules'=>cfg['route']['rules'].last(4),'final'=>'Choice'}}
  native['inbounds'] = [{'type'=>'mixed','listen'=>'0.0.0.0','listen_port'=>8989}]
  clean,meta = verify(sub,JSON.generate(native))
  raise unless meta['format']=='sing-box' && clean['inbounds'].last['listen']=='127.0.0.1'
  custom = yaml.sub('interval: 300','interval: 420, tolerance: 120, url: "https://example.org/custom"')
  cfg2,meta2 = verify(sub,custom)
  raise unless cfg2['outbounds'][1].values_at('interval','tolerance','url')==['420s',120,Portable::PROBE]
  raise unless meta2['probeReplaced'] && meta2['groups'][1]['interval']==420
  short, = verify(sub,yaml.sub('interval: 300','interval: 15'))
  raise unless short['outbounds'][1]['interval']=='60s'
  original = native['outbounds'][1]
  native['outbounds'][1] = original.merge('tolerance'=>77,'interval'=>'5m30s')
  result,meta2 = verify(sub,JSON.generate(native))
  raise unless result['outbounds'][1].values_at('interval','tolerance')==['330s',77] && !meta2['probeReplaced']
  native['outbounds'][1] = original.merge('interrupt_exist_connections'=>true)
  reject(JSON.generate(native))
  native['outbounds'][1] = original.merge('interval'=>'bad')
  reject(JSON.generate(native))
  native['outbounds'][1] = original
  puts 'URL test timing, tolerance, changed probe disclosure and unsupported interruption OK'
  unsupported = yaml+"dns: {enable: true}\n"
  reject(unsupported)
  minimal,meta = verify(sub,unsupported,'nodes')
  raise unless meta['nodesOnly'] && meta['groups'].length==1 && minimal.dig('route','rules').last['ip_is_private']
  raise unless meta['generatedGroup'] && meta['generatedRoute']
  reject(yaml.sub('One, Two]}','Choice, Two]}'))
  reject(yaml.sub('MATCH,Choice','MATCH,Missing'))
  reject(yaml.sub('DOMAIN,example.org','GEOIP,CN'))
  reject('ss://aes-128-gcm:redaction-value@192.0.2.1:443?plugin=unsupported')
  reject('trojan://redaction-value@192.0.2.1:443?insecure=true')
  reject(links[0]+"\n"+links[0])
  reject('proxies: [!ruby/object:Object {}]')
  reject(JSON.generate({'outbounds'=>[cfg['outbounds'][3].merge('certificate_path'=>'redaction-value')]}))
  puts 'Clash and native JSON routes, explicit nodes-only mode, cycle and unsafe options rejected OK'
  sub.define_singleton_method(:download) do |uri,**_options|
    raise unless uri.host == 'example.org'
    metadata({'subscription-userinfo'=>'upload=12; download= 34; total=800; expire=1893456000',
              'profile-update-interval'=>'999'})
    text
  end
  _,meta,source = verify(sub,'https://example.org/sub')
  raise unless meta['quota']['download']==34 && meta['refreshHours']==168 && !meta['local'] && source['mode']=='auto'
  puts 'subscription quota, expiry and interval clamp OK'
end

# A single subscription URL can return a native companion for advanced policy.
Dir.mktmpdir('paired-',ENV.fetch('SINGBAR_TMP',Dir.tmpdir)) do |root|
  sub = Subscription.new(root,core)
  requests = []
  clash = {
    'proxies'=>[{'type'=>'ss','name'=>'One','server'=>'192.0.2.1','port'=>443,'cipher'=>'aes-128-gcm','password'=>'example'}],
    'proxy-groups'=>[{'name'=>'Choice','type'=>'select','proxies'=>['Ordered']},
                     {'name'=>'Ordered','type'=>'fallback','proxies'=>['One']}],
    'rules'=>['GEOIP,private,DIRECT','MATCH,Choice']
  }
  native = {
    'dns'=>{'servers'=>[{'type'=>'local','tag'=>'system'}],'final'=>'system'},
    'route'=>{'auto_detect_interface'=>true,'default_domain_resolver'=>'system','final'=>'Choice',
              'rule_set'=>[],'rules'=>[{'clash_mode'=>'global','outbound'=>'Choice'},{'ip_is_private'=>true,'outbound'=>'DIRECT'}]},
    'outbounds'=>[
      {'type'=>'shadowsocks','tag'=>'One','server'=>'192.0.2.1','server_port'=>443,'method'=>'aes-128-gcm','password'=>'example'},
      {'type'=>'selector','tag'=>'Choice','outbounds'=>['Ordered']},
      {'type'=>'urltest','tag'=>'Ordered','outbounds'=>['One'],'url'=>'https://example.org/check'},
      {'type'=>'direct','tag'=>'DIRECT'}]
  }
  sub.define_singleton_method(:download) do |uri,**_opts|
    raise 'changed endpoint' unless [uri.scheme,uri.host,uri.port,uri.path]==['https','example.org',443,'/subscription']
    params = URI.decode_www_form(uri.query.to_s).to_h
    requests << params['format']
    JSON.generate(params['format']=='singbox' ? native : clash)
  end
  url = 'https://example.org/subscription'
  _,meta,source = verify(sub,url)
  raise unless requests==[nil,'singbox'] && meta['format']=='双格式' && source['mode']=='pair' && meta['ruleCount']==2
  clash['rule-providers'] = {}
  raise unless verify(sub,url)[2]['mode']=='pair'
  clash.delete('rule-providers')
  original = native['outbounds'].first
  [{'password'=>'redaction-value'}, {'type'=>'vless'}, {'detour'=>'Choice'},
   {'tls'=>{'enabled'=>true}}, {'transport'=>{'type'=>'ws','path'=>'/redaction-value'}}].each do |change|
    native['outbounds'][0] = original.merge(change)
    begin
      sub.normalize(clash,native,{})
      abort 'different node accepted'
    rescue SyncError => e
      raise if e.message.include?('redaction-value')
    end
  end
  native['outbounds'][0] = original
  puts 'paired profiles reject swapped credentials, protocol, detour, TLS and transport OK'
  requests.clear
  native['route']['final'] = 'DIRECT'
  begin
    verify(sub,url)
    abort 'accepted mismatched companion'
  rescue SyncError
    raise unless requests==[nil,'singbox']
  end
  requests.clear
  verify(sub,url,'nodes')
  raise unless requests==[nil]
  requests.clear
  reject(JSON.generate(clash))
  raise unless requests.empty?
  puts 'same-origin automatic pair, two requests only, rejected mismatch and explicit nodes-only OK'
end
