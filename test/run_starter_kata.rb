# Piped into `ruby` inside the web pod by bin/test_traffic_light_saved.sh.
# Creates a "Bash, bats" kata through nginx, then runs its starter files through
# web's run_tests, as a browser does. The starter code answers 54 where its
# test expects 42, so the one correct outcome is red.
# Prints the new kata's id on success; exits non-zero with a message otherwise.
require 'json'
require 'net/http'
require 'socket'
require 'uri'

LANGUAGE = 'Bash, bats'
EXERCISE = 'Fizz Buzz'
CSRF_TOKEN = 'test-traffic-light-saved'

def post_json(host, port, path, args)
  # Answers the parsed JSON reply to one JSON POST.
  http = Net::HTTP.new(host, port)
  http.read_timeout = 120
  reply = http.post(path, JSON.generate(args), 'Content-Type' => 'application/json')
  abort("POST #{host}#{path} answered #{reply.code}: #{reply.body[0, 500]}") unless reply.code == '200'
  JSON.parse(reply.body)
end

def services
  # Answers [hostname, port] for every Service the chart installs, from the
  # cyber-dojo-env ConfigMap every pod gets as its environment.
  # Aborts when there are none, so a missing environment cannot pass as ready.
  found = ENV.keys.sort.filter_map do |key|
    name = key[/\ACYBER_DOJO_(\w+)_HOSTNAME\z/, 1] or next
    [ENV.fetch(key), Integer(ENV.fetch("CYBER_DOJO_#{name}_PORT"))]
  end
  abort('no CYBER_DOJO_*_HOSTNAME in the environment') if found.empty?
  found
end

def wait_until_routed(host, port)
  # Returns once a TCP connection to host's Service opens, trying once a
  # second; aborts with the last error after 30 tries. A pod passes its
  # readiness probe, and helm --wait returns, before its Service routes to it.
  last = nil
  30.times do
    begin
      Socket.tcp(host, port, connect_timeout: 1) {}
      return
    rescue StandardError => e
      last = "#{e.class}: #{e.message}"
    end
    sleep 1
  end
  abort("#{host}:#{port} not routed after 30s, last #{last}")
end

def post_run_tests(id, form)
  # Answers web's parsed JSON reply to one run_tests form POST, sent with the
  # double-submit CSRF token a browser holds as both cookie and header.
  http = Net::HTTP.new('nginx', 80)
  http.read_timeout = 120
  request = Net::HTTP::Post.new("/kata/run_tests/#{id}")
  request['Cookie'] = "csrf_token=#{CSRF_TOKEN}"
  request['X-CSRF-Token'] = CSRF_TOKEN
  request.set_form_data(form)
  reply = http.request(request)
  abort("run_tests answered #{reply.code}: #{reply.body[0, 500]}") unless reply.code == '200'
  JSON.parse(reply.body)
end

services.each { |host, port| wait_until_routed(host, port) }
id = post_json('nginx', 80, '/creator/create.json',
               { type: 'kata', language_name: LANGUAGE, exercise_name: EXERCISE })['id']
manifest = post_json('languages-start-points', 4524, '/manifest', { name: LANGUAGE })['manifest']

form = {
  'image_name' => manifest['image_name'],
  'max_seconds' => (manifest['max_seconds'] || 10).to_s,
  'rag_lambda' => manifest['rag_lambda'].to_s,
  'index' => '1'
}
manifest['visible_files'].each do |filename, file|
  form["file_content[#{filename}]"] = file['content']
end

# A runner with an empty Docker daemon answers pulling until it has the image.
outcome = nil
60.times do
  outcome = post_run_tests(id, form)['outcome']
  break unless outcome == 'pulling'
  sleep 5
end
abort("kata #{id}: expected outcome red, got #{outcome}") unless outcome == 'red'
puts id
