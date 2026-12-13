'use strict';
'require view';
'require fs';
'require ui';
'require request';
'require rpc';

function destFor(name) {
	if (/\.apk$/i.test(name))
		return '/tmp/localpkg-upload.apk';
	if (/\.ipk$/i.test(name))
		return '/tmp/localpkg-upload.ipk';
	return null;
}

function uploadAndInstall(file, log) {
	var dest = destFor(file.name);

	if (!dest) {
		ui.addNotification(null, E('p', '只接受 .apk 或 .ipk。'));
		return;
	}

	log.textContent = '正在上传 ' + file.name + ' …';

	var data = new FormData();
	data.append('sessionid', rpc.getSessionID());
	data.append('filename', dest);
	data.append('filedata', file);

	request.post(L.env.cgi_base + '/cgi-upload', data, { timeout: 0 }).then(function(res) {
		var reply = res.json();
		if (L.isObject(reply) && reply.failure)
			throw new Error(reply.message || '上传失败');
		log.textContent = '正在安装 ' + file.name + ' …';
		return fs.exec('/usr/libexec/localpkg-install', [ dest ]);
	}).then(function(res) {
		var text = ((res.stdout || '') + (res.stderr || '')).trim();
		log.textContent = text || '安装完成。';
		if (res.code !== 0)
			ui.addNotification(null, E('p', text || ('安装失败，退出码 ' + res.code)));
		fs.remove(dest).catch(function() {});
	}).catch(function(err) {
		log.textContent = err.message || String(err);
		ui.addNotification(null, E('p', log.textContent));
		fs.remove(dest);
	});
}

return view.extend({
	render: function() {
		var log = E('pre', { 'id': 'localpkg-log', 'style': 'white-space:pre-wrap' });
		var zone = E('div', {
			'class': 'cbi-section',
			'style': 'border:2px dashed #888;padding:48px;text-align:center',
			'dragover': function(ev) {
				ev.preventDefault();
				ev.currentTarget.style.background = '#eef';
			},
			'dragleave': function(ev) {
				ev.currentTarget.style.background = '';
			},
			'drop': function(ev) {
				ev.preventDefault();
				ev.currentTarget.style.background = '';
				var file = ev.dataTransfer && ev.dataTransfer.files && ev.dataTransfer.files[0];
				if (file)
					uploadAndInstall(file, log);
			}
		}, [
			E('p', {}, '把 .apk 或 .ipk 拖到这里'),
			E('button', {
				'class': 'btn cbi-button-action',
				'click': function() {
					var input = E('input', {
						'type': 'file',
						'accept': '.apk,.ipk',
						'style': 'display:none',
						'change': function(ev) {
							if (ev.target.files[0])
								uploadAndInstall(ev.target.files[0], log);
						}
					});
					document.body.appendChild(input);
					input.click();
				}
			}, '或者选择文件')
		]);

		return E([
			E('h2', {}, '本地安装软件包'),
			E('div', { 'class': 'cbi-map-descr' },
				'25.12 的软件包是 .apk，拖进来就会安装。如果系统里有 opkg，也可以拖入 .ipk。'),
			zone,
			log
		]);
	},

	handleSave: null,
	handleSaveApply: null,
	handleReset: null
});
