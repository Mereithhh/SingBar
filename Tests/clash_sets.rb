# frozen_string_literal: true
require 'tmpdir'
require 'stringio'
require_relative '../tools/sync'
File.umask(0077)
core = File.expand_path(ENV.fetch('SINGBOX_BIN') { File.join(ENV.fetch('SINGBAR_BUILD','build'),'SingBar.app/Contents/Helpers/SingBarCore') })
abort 'Build SingBar first' unless File.executable?(core)

def snapshot(sub,link,mode='auto')
  original,$stdout = $stdout,StringIO.new
  sub.snapshot(link:link,mode:mode)
  path = File.join(sub.instance_variable_get(:@root),$stdout.string.strip)
  [path]+%w[profile meta source].map { |name| JSON.parse(File.read(File.join(path,name+'.json'))) }
ensure
  $stdout = original
end

def reject(sub,body,mode='online')
  root = sub.instance_variable_get(:@root)
  before = Dir.children(root).sort
  snapshot(sub,body,mode)
  raise 'invalid rule set accepted'
rescue SyncError => e
  raise if e.message.include?('redaction-value') || before != Dir.children(root).sort
end

node = {'name'=>'A','type'=>'ss','server'=>'192.0.2.1','port'=>443,'cipher'=>'aes-128-gcm','password'=>'example'}
inline = {'type'=>'inline','behavior'=>'domain','payload'=>['+.example.org']}
remote = {'type'=>'http','behavior'=>'domain','url'=>'https://rules.example.org/sites?key=redaction-value',
          'path'=>'../../redaction-value','interval'=>3600}
source = {'proxies'=>[node],'rule-providers'=>{'one'=>remote},'rules'=>['RULE-SET,one,A','MATCH,DIRECT']}
def with_set(source,provider)
  JSON.generate(source.merge('rule-providers'=>{'one'=>provider}))
end
Dir.mktmpdir('sets-',ENV.fetch('SINGBAR_TMP',Dir.tmpdir)) do |dir|
  sub = Subscription.new(dir,core)
  %w[https://127.0.0.1/x https://[::1]/x https://10.1.2.3/x https://169.254.169.254/path].each do |url|
    reject(sub,with_set(source,remote.merge('url'=>url)))
  end
  calls = []
  payload = "payload:\n  - '+.example.org'\n  - '*.star.test'\n"
  sub.define_singleton_method(:download) do |uri,**options|
    calls << [uri.path,options[:etag]]
    if uri.host == 'example.org'
      metadata({'subscription-userinfo'=>'download=128; total=256'})
      next JSON.generate(source)
    end
    raise unless uri.host=='rules.example.org' && options[:provider]
    case uri.path
    when '/sites' then [options[:etag] ? nil : payload,'"v1"']
    when '/ips' then ["# comment\n\n192.0.2.0/24\n// comment\n2001:db8::/32\n",nil]
    else raise 'unreferenced rule was downloaded'
    end
  end
  reject(sub,JSON.generate(source),'auto')
  _,cfg,meta = snapshot(sub,JSON.generate(source),'nodes')
  raise unless meta['nodesOnly'] && cfg['route']['rule_set'].empty?
  reject(sub,with_set(source,remote.merge('type'=>'file')))
  reject(sub,with_set(source,remote.merge('format'=>'mrs')))
  reject(sub,with_set(source,remote.merge('header'=>{})))
  %w[http://example.org/x https://redaction-value@example.org/x https://example.org/#redaction-value].each do |url|
    reject(sub,with_set(source,remote.merge('url'=>url)))
  end
  reject(sub,with_set(source,remote.merge('behavior'=>'ipcidr')))
  reject(sub,JSON.generate(source.merge('rule-providers'=>{})))
  reject(sub,JSON.generate(source.merge('rules'=>['RULE-SET,one,A,src','MATCH,A'])))
  reject(sub,JSON.generate(source.merge('rules'=>['RULE-SET,one,missing','MATCH,A'])))
  [[],['+.*.test'],['foo/bar'],['*.x(.*)'],Array.new(129,'*.a.test')].each do |items|
    reject(sub,with_set(source,inline.merge('payload'=>items)))
  end
  ['DOMAIN-REGEX,.*','DOMAIN,redaction-value,A','IP-CIDR,192.0.2.0/24','IP-CIDR,bad','RULE-SET,nested',
   'MATCH','DST-PORT,65536','SRC-PORT,-1','NETWORK,unknown','DOMAIN-KEYWORD,'].each do |item|
    reject(sub,with_set(source,inline.merge('behavior'=>'classical','payload'=>[item])))
  end
  raise unless calls.empty?
  puts 'private URLs, remote opt-in, nodes only, invalid references, CIDR resolution and unsafe patterns OK'
  source['rule-providers'].merge!('two'=>inline,'three'=>remote.merge('behavior'=>'ipcidr','format'=>'text','url'=>'https://rules.example.org/ips'),
    'unused'=>remote.merge('url'=>'https://rules.example.org/unused'))
  source['rules'] = ['RULE-SET,one,A','RULE-SET,two,DIRECT','RULE-SET,three,REJECT,no-resolve','RULE-SET,one,DIRECT','MATCH,A']
  dir1,cfg,meta,src = snapshot(sub,'https://example.org/feed','online')
  raise unless calls == [['/feed',nil],['/sites',nil],['/ips',nil]]
  raise unless src['mode']=='online' && meta['ruleSets']=={'count'=>3,'entries'=>5,'remote'=>2} && meta['quota']['download']==128
  raise if JSON.generate([cfg,meta,src]).include?('redaction-value')
  raise unless cfg['route']['rule_set'].map { |s| s['path'] } == %w[rules-0.srs rules-1.srs rules-2.srs]
  raise unless cfg['route']['rules'].last(4).map { |r| r['rule_set'] } == %w[one two three one]
  raise if File.exist?(File.join(dir1,'input.json'))
  sub.atomic('index.json',{'current'=>File.basename(dir1)})
  calls.clear
  dir2,_,meta2 = snapshot(sub,nil)
  raise unless calls == [['/feed',nil],['/sites','"v1"'],['/ips',nil]] && meta2['ruleSets']==meta['ruleSets']
  raise unless meta2['ruleFiles']==meta['ruleFiles'] && meta2['ruleFiles'].size==1
  3.times do |i|
    a,b = [dir1,dir2].map { |d| File.join(d,"rules-#{i}.srs") }
    raise unless File.identical?(a,b)==false && File.binread(a)==File.binread(b) && (File.stat(b).mode & 0777)==0600
  end
  source['rule-providers']['one'] = remote.merge('behavior'=>'classical')
  reject(sub,nil)
  raise unless calls.last==['/sites',nil]
  source['rule-providers']['one'] = remote
  File.binwrite(File.join(dir1,'rules-0.srs'),'SRS-corrupt')
  calls.clear
  snapshot(sub,nil)
  raise unless calls[1]==['/sites',nil]
  online = source.dup
  source['rule-providers'] = {'one'=>inline}
  source['rules'] = ['RULE-SET,one,A','MATCH,DIRECT']
  inline_dir,_,inline_meta,inline_src = snapshot(sub,nil)
  raise unless inline_meta['onlineRules'] && inline_src['mode']=='online'
  raise unless snapshot(sub,'https://example.org/feed','online').last['mode']=='auto'
  sub.atomic('index.json',{'current'=>File.basename(inline_dir)})
  source.replace(online)
  raise unless snapshot(sub,nil).last['mode']=='online'
  payload = "payload: [!ruby/object:Object {}]\n"
  reject(sub,nil)
  puts 'online YAML/text, request counts, private files, refresh validators, behavior change and corruption OK'
  sites = (1..10_000).map { |i| "host-#{i}.example.org" }
  profile = source.merge('rules'=>Array.new(10,'RULE-SET,one,A')+['MATCH,DIRECT'])
  body = with_set(profile,inline.merge('payload'=>sites))
  large,cfg,meta = snapshot(sub,body)
  size = File.size(File.join(large,'rules-0.srs'))
  raise unless cfg['route']['rule_set'].size == 1 && meta['ruleCount']==11 && meta['ruleSets']['entries']==10_000
  raise unless JSON.generate(cfg).bytesize < 4096
  puts "10,000 domains (#{JSON.generate(sites).bytesize} bytes JSON), ten references, one #{size} byte SRS, #{JSON.generate(cfg).bytesize} byte profile OK"
end
