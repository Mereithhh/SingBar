# frozen_string_literal: true
require_relative '../tools/sync'
s = Subscription.allocate
hosts = {'studio-2'=>'100.64.2.1'}
clash = {'hosts'=>hosts,'x-magic-dns'=>true}
dns = {'servers'=>[{'tag'=>'tailnet-hosts','type'=>'hosts','predefined'=>{'studio-2'=>['100.64.2.1']}}],
       'rules'=>[{'domain'=>['studio-2'],'server'=>'tailnet-hosts'}]}
short = {'action'=>'route-options','domain'=>['studio-2'],'override_address'=>'100.64.2.1'}
mesh = s.magic_hosts(clash,dns)
s.check_rules(['MATCH,DIRECT'],{'rules'=>[short],'final'=>'DIRECT'},[],mesh)
[proc { s.magic_hosts(clash.merge('hosts'=>{'studio-2'=>'127.0.0.1'}),dns) },
 proc { s.magic_hosts(clash,dns.merge('rules'=>[])) },
 proc { s.check_rules(['MATCH,DIRECT'],{'rules'=>[short.merge('override_address'=>'100.64.2.2')],'final'=>'DIRECT'},[],mesh) },
 proc { s.check_rules(['MATCH,DIRECT'],{'rules'=>[short],'final'=>'DIRECT'}) }].each do |invalid|
  begin
    invalid.call
    abort 'unverified short name accepted'
  rescue SyncError
  end
end
rules = ['AND,((DOMAIN-SUFFIX,example.org),(NETWORK,UDP)),DIRECT',
         'DST-PORT,80/443/8080,DIRECT','MATCH,DIRECT']
route = {'rules'=>[{'type'=>'logical','mode'=>'and','rules'=>[{'domain_suffix'=>['example.org']},{'network'=>['udp']}],'outbound'=>'DIRECT'},
                   {'port'=>[80,443,8080],'outbound'=>'DIRECT'}],'final'=>'DIRECT'}
s.check_rules(rules,route)
mutations = [proc{|r|r['rules'][0]['rules'][1]['network']=['tcp']},
 proc{|r|r['rules'][1]['port'][1]=444},proc{|r|r['rules'].reverse!},
 proc{|r|r['final']='OTHER'},proc{|r|r['rules'].pop},
 proc{|r|r['rules'][1]['invert']=true},proc{|r|r['rules'][0]['network']='tcp'},
 proc{|r|r['rules'][1]['domain']='example.org'},
 proc{|r|r['rules'][1]['action']='sniff'},
 proc{|r|r['rules'].insert(1,{'clash_mode'=>'direct','outbound'=>'DIRECT'})},
 proc{|r|r['rules'].unshift({'action'=>'sniff','domain'=>'example.org'})},
 proc{|r|r['rules'].unshift({'action'=>'hijack-dns','protocol'=>'tcp'})},
 proc{|r|r['rules'].unshift({'clash_mode'=>'direct','outbound'=>'OTHER'})},
 proc{|r|r['rules'].unshift({'clash_mode'=>'global','outbound'=>'DIRECT'})},
 proc{|r|r['rules'].unshift({'clash_mode'=>'direct','outbound'=>'DIRECT','domain'=>'example.org'})},
 proc{|r|2.times { r['rules'].unshift({'clash_mode'=>'direct','outbound'=>'DIRECT'}) }}]
mutations.each do |change|
  bad = JSON.parse(JSON.generate(route))
  change.call(bad)
  begin
    s.check_rules(rules,bad)
    abort 'different rule accepted'
  rescue SyncError
  end
end
prefix = [{'action'=>'sniff'}, {'action'=>'hijack-dns','protocol'=>['dns']},
          {'clash_mode'=>'direct','outbound'=>'DIRECT'}, {'clash_mode'=>'global','outbound'=>'Choice'}]
s.check_rules(rules, route.merge('rules'=>prefix+route['rules']),['Choice'])
puts "rule integrity OK (#{mutations.size} regressions and valid system prefix)"

require 'tmpdir'
Dir.mktmpdir('source-test-',ENV.fetch('SINGBAR_TMP',Dir.tmpdir)) do |root|
  sub = Subscription.new(root, '/usr/bin/false')
  begin
    sub.source
    abort 'empty profile should require explicit setup'
  rescue SyncError
  end
  example = "https://example.org/api/sub/example?format=singbox"
  abort 'direct subscription link rejected' unless sub.from_link(example).fetch('url') == example
  ['http://example.invalid', 'https://user@example.org/api/sub/sample', example + '#fragment',
   example + "\ninvalid", example.sub("https:", "file:"), example + 'a'*4097].each do |link|
    begin
      sub.from_link(link)
      abort 'invalid subscription link accepted'
    rescue SyncError => e
      abort 'credential in error' if e.message.include?(link)
    end
  end
  first, second, invalid = ['a'*24,'b'*24,'c'*24]
  [first,second,invalid].each { |id| Dir.mkdir(File.join(root,id),0700) }
  sub.atomic('source.json',{'label'=>'legacy'})
  sub.atomic('index.json',{'current'=>first})
  abort 'legacy migration failed' unless sub.source.fetch('label') == 'legacy'
  sub.atomic(File.join(second,'source.json'),{'label'=>'accepted'})
  sub.atomic(File.join(invalid,'source.json'),{'label'=>'rejected'})
  abort 'rejected import took over' unless sub.source.fetch('label') == 'legacy'
  sub.atomic('index.json',{'current'=>second,'previous'=>first})
  abort 'source and index diverged' unless sub.source.fetch('label') == 'accepted'
  sub.atomic('index.json',{'current'=>first,'previous'=>second})
  abort 'rollback failed' unless sub.source.fetch('label') == 'legacy'
  sub.atomic('index.json',{'current'=>'../bad'})
  begin
    sub.source
    abort 'invalid source path accepted'
  rescue SyncError
  end
end
puts 'source import, rejected update and rollback stay with active index OK'

Dir.mktmpdir('rule-test-',ENV.fetch('SINGBAR_TMP',Dir.tmpdir)) do |root|
  src = File.join(root,'old')
  dst = File.join(root,'new')
  Dir.mkdir(src); Dir.mkdir(dst)
  def rule(i)
    {'tag'=>"t#{i}",'url'=>"https://example.invalid/rules/#{i}"}
  end
  version = '"abc"'
  initial = RuleFiles.new(nil).stage([rule(0),rule(1),rule(2),rule(3)],src) do |uri,tag|
    raise if tag
    ["SRS-#{uri.path}",version]
  end
  File.write(File.join(src,'meta.json'),JSON.generate({'ruleFiles'=>initial}))
  File.write(File.join(src,'rules-1.srs'),'SRS-broken')
  File.unlink(File.join(src,'rules-3.srs'))
  files = RuleFiles.new(src)
  updated = files.stage([rule(2),rule(0),rule(1),rule(3),rule(4)],dst) do |uri,tag|
    case uri.path
    when '/rules/0'
      raise unless tag==version
      [nil,tag]
    when '/rules/2'
      raise unless tag==version
      ['SRS-updated','"new"']
    else
      raise if tag
      ['SRS-replaced',version]
    end
  end
  raise unless updated.size==5
  actual = (0..4).map { |i| File.binread(File.join(dst,"rules-#{i}.srs")) }
  raise unless actual==%w[SRS-updated SRS-/rules/0 SRS-replaced SRS-replaced SRS-replaced]
  raise if files.valid_tag?("bad\r\nheader") || files.valid_tag?(nil)
  begin
    files.save_one(rule(9),8,dst) { [nil,nil] }
    abort '304 without prior file accepted'
  rescue SyncError
  end
  begin
    files.save_one(rule(2),7,dst) { ['bad',version] }
    abort 'broken replacement accepted'
  rescue SyncError
  end
  raise if File.exist?(File.join(dst,'rules-7.srs'))
end
puts 'rule cache reordering, 304, changed source, invalid files and validators OK'
