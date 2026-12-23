function test_shared_label_rendering() {
    var panel = {
        id: 'label_test',
        el: { dom: {} },
        host: { name: '<test>', state: 0, acknowledged: 1, last_check: 100000, private_field: 'hidden' },
        xdata: {}
    };
    var render = function(label) {
        var warnings = TP.labelWarnings(panel, 'label');
        var html = TP.IconLabel.prototype.setIconLabelDynamicText.call(panel, label, warnings);
        warnings.finish();
        return html;
    };
    // The harness serves the test page over file://, where images are not
    // rewritten to the page origin. The same-origin rewrites only apply on
    // http(s) pages, so gate those assertions on the page protocol.
    var isHttp = /^https?:$/.test(window.location.protocol);
    var cases = [
        ['Healthy', 'Healthy'],
        ['<b>{{name}}</b><br>', '<b>&lt;test&gt;</b><br>'],
        ['<b title=x>label</b>', '<b title="x">label</b>'],
        ['<img border=1 width="50%" height=16 hspace=2 vspace=3 align=middle onload="unused">',
         '<img border="1" width="50%" height="16" hspace="2" vspace="3" align="middle">'],
        ['<p align=right border=1><font color=red face=serif size=3>Alert</font><br clear=all></p>',
         '<p align="right"><font color="red" face="serif" size="3">Alert</font><br clear="all"></p>'],
        ['<span class="site-label warning" onclick="unused">label</span>', '<span class="site-label warning">label</span>'],
        ['<img src="../plugins/panorama/images/server.png" alt="Server">',
         isHttp ? '<img alt="Server" src="'+new URL('../plugins/panorama/images/server.png', document.baseURI).href+'">'
                : '<img alt="Server">'],
        ['<img src="https://example.invalid/icon.png" alt="Remote">', '<img alt="Remote">'],
        ['<img src="/other/icon.PNG?v=2#main">',
         isHttp ? '<img src="'+window.location.origin+'/other/icon.PNG?v=2#main">' : '<img>'],
        ['<img src="'+window.location.origin+'/icon.webp">',
         isHttp ? '<img src="'+window.location.origin+'/icon.webp">' : '<img>'],
        ['<img src="//example.invalid/image.svg">', '<img>'],
        ['<img src="/download?name=icon.png">', '<img>'],
        ['<span style="color: {{state == 0 ? \'green\' : \'red\'}}; position: fixed" onclick="unused">{{name}}</span>',
         '<span style="color: green;">&lt;test&gt;</span>'],
        ['{{private_field}}{{window}}{{TP}}', ''],
        ['<style>b{color:red}</style><b>label</b>', '<b>label</b>'],
        ['{{sprintf("%02d", acknowledged + 1)}}', '02'],
        ['{{strftime("%Y", last_check)}}', '1970'],
        ['{{if(acknowledged) {"yes"} else {"no"}}}', 'yes'],
        ['{{nl2br("a\\nb")}}', 'a<br>b'],
        ["{{panel['constructor']}}", ''],
        ['{{name.toString()}}', ''],
        ['{{toString()}}', ''],
        ['{{constructor}}', '']
    ];
    TP.availabilities = TP.availabilities || {};
    var opts = {d: '24h'};
    var cached = {};
    cached[Ext.JSON.encode(opts)] = {last: 99.5, last_refresh: Date.now()/1000};
    TP.availabilities[panel.id] = cached;
    cases.push(['{{sprintf("%.2f", availability({d: "24h"}))}}', '99.50']);
    var originalWarn = console.warn;
    var logs = [];
    try {
        console.warn = function(message) { logs.push(message); };
        var result = document.createElement('div');
        var image = "url('/assets/pattern.png?v=2')";
        result.innerHTML = render('<span style="background-image: '+image+'">label</span>');
        if(!isHttp && result.firstChild.style.backgroundImage) { throw Error('unexpected background on non-http page'); }
        if(isHttp && result.firstChild.style.backgroundImage != 'url("'+window.location.origin+'/assets/pattern.png?v=2")') { throw Error('missing label background'); }
        result.innerHTML = render('<span style="background-image: '+image+', url(https://example.invalid/icon.png)">label</span>');
        if(result.firstChild.style.backgroundImage) { throw Error('unexpected layered background'); }
        result.innerHTML = render('<span style="border: 1px solid red; border-image-source: url(icon.png)">label</span>');
        var style = result.firstChild.style;
        if(style.borderTop != '1px solid red' || /url/i.test(style.borderImageSource)) { throw Error('invalid label border'); }
        cases.forEach(function(c) {
            var actual = render(c[0]);
            if(actual !== c[1]) { throw Error(c[0]+': expected '+c[1]+', got '+actual); }
        });
        var bad = '<aside></aside><b data-other="secret" style="position: fixed">{{unknownField}}{{unknownFn()}}</b>';
        logs.length = 0;
        render(bad);
        render(bad);
        if(logs.length != 1 || logs[0].indexOf('secret') >= 0) { throw Error('invalid label warning log'); }
        ['aside', 'data-other', 'position', 'unknownField', 'unknownFn'].forEach(function(name) {
            if(panel.labelWarning.indexOf(name) < 0) { throw Error('missing warning for '+name); }
        });
        render('Healthy');
        if(panel.labelWarning) { throw Error('label warning did not clear'); }
    } finally {
        console.warn = originalWarn;
        delete TP.availabilities[panel.id];
    }
    return 1;
}

function test_maintenance_text_rendering() {
    var tab = {
        id: 'maintenance_test',
        readonly: true,
        maintEl: { hide: function() {} },
        maintenanceMask: {},
        isActiveTab: function() { return false; }
    };
    var cases = [
        ['back at 14:00', 'back at 14:00'],
        ['back at <b>14:00</b>', 'back at <b>14:00</b>'],
        ['<img src=x onerror="unused"><script>unused()</script><b onclick="unused">back</b> soon', '<img><b>back</b> soon']
    ];
    var originalWarn = console.warn;
    var logs = [];
    try {
        console.warn = function(message) { logs.push(message); };
        cases.forEach(function(c) {
            tab.maintenance = c[0];
            TP.Pantab.prototype.applyMaintenance.call(tab);
            if(tab.maintenanceMask.msg !== c[1]) { throw Error(c[0]+': expected '+c[1]+', got '+tab.maintenanceMask.msg); }
        });
        if(logs.length != 1 || tab.maintenanceWarning.indexOf('onerror') < 0) { throw Error('missing maintenance warning'); }
    } finally {
        console.warn = originalWarn;
    }
    return 1;
}

function test_get_group_status_unknown() {
    var group = {"hosts":{"ack_down":0,"ack_unreachable":0,
                          "down":0, "pending":0, "unreachable":0,"up":0,
                          "downtime_down":0,"downtime_unreachable":0,"downtime_up":0,
                          "plain_down":0,"plain_pending":0,"plain_unreachable":0,"plain_up":0},
                 "services":{"ack_critical":0,"ack_unknown":0,"ack_warning":0,
                             "critical":1, "unknown":1,"warning":1, "ok":1,"pending":1,
                             "downtime_critical":0,"downtime_ok":0,"downtime_unknown":0,"downtime_warning":0,
                             "plain_critical":1,"plain_ok":1,"plain_pending":1,"plain_unknown":1,"plain_warning":1
                            }};

    var res = TP.get_group_status({
        group:          group,
        incl_ack:       false,
        incl_downtimes: false,
        incl_svc:       true,
        incl_hst:       false
    });
    //diag(Ext.JSON.encode(res));
    if(res.state != 3) {
        throw Error("res state failed: expected 3 got "+res.state);
    }
    if(res.acknowledged != false) {
        throw Error("res acknowledged failed: expected false got "+res.acknowledged);
    }
    if(res.downtime != false) {
        throw Error("res downtime failed: expected false got "+res.downtime);
    }
    if(res.hostProblem != false) {
        throw Error("res hostProblem failed: expected false got "+res.hostProblem);
    }
    return 1;
}

function test_get_group_status_critical() {
    var group = {"hosts":{"ack_down":0,"ack_unreachable":0,
                          "down":0, "pending":0, "unreachable":0,"up":0,
                          "downtime_down":0,"downtime_unreachable":0,"downtime_up":0,
                          "plain_down":0,"plain_pending":0,"plain_unreachable":0,"plain_up":0},
                 "services":{"ack_critical":0,"ack_unknown":0,"ack_warning":0,
                             "critical":1, "unknown":1,"warning":1, "ok":1,"pending":1,
                             "downtime_critical":0,"downtime_ok":0,"downtime_unknown":1,"downtime_warning":0,
                             "plain_critical":1,"plain_ok":1,"plain_pending":1,"plain_unknown":0,"plain_warning":1
                            }};

    var res = TP.get_group_status({
        group:          group,
        incl_ack:       false,
        incl_downtimes: false,
        incl_svc:       true,
        incl_hst:       false
    });
    //diag(Ext.JSON.encode(res));
    if(res.state != 2) {
        throw Error("res state failed: expected 2 got "+res.state);
    }
    if(res.acknowledged != false) {
        throw Error("res acknowledged failed: expected false got "+res.acknowledged);
    }
    if(res.downtime != false) {
        throw Error("res downtime failed: expected false got "+res.downtime);
    }
    if(res.hostProblem != false) {
        throw Error("res hostProblem failed: expected false got "+res.hostProblem);
    }
    return 1;
}

function test_get_group_status_unknown_downtime() {
    var group = {"hosts":{"ack_down":0,"ack_unreachable":0,
                          "down":0, "pending":0, "unreachable":0,"up":0,
                          "downtime_down":0,"downtime_unreachable":0,"downtime_up":0,
                          "plain_down":0,"plain_pending":0,"plain_unreachable":0,"plain_up":0},
                 "services":{"ack_critical":0,"ack_unknown":0,"ack_warning":0,
                             "critical":0, "unknown":1,"warning":0, "ok":1,"pending":0,
                             "downtime_critical":0,"downtime_ok":0,"downtime_unknown":1,"downtime_warning":0,
                             "plain_critical":0,"plain_ok":1,"plain_pending":0,"plain_unknown":0,"plain_warning":0
                            }};

    var res = TP.get_group_status({
        group:          group,
        incl_ack:       false,
        incl_downtimes: false,
        incl_svc:       true,
        incl_hst:       false
    });
    //diag(Ext.JSON.encode(res));
    if(res.state != 3) {
        throw Error("res state failed: expected 3 got "+res.state);
    }
    if(res.acknowledged != false) {
        throw Error("res acknowledged failed: expected false got "+res.acknowledged);
    }
    if(res.downtime != true) {
        throw Error("res downtime failed: expected true got "+res.downtime);
    }
    if(res.hostProblem != false) {
        throw Error("res hostProblem failed: expected false got "+res.hostProblem);
    }
    return 1;
}

function test_get_group_status_unknown_incl_downtime() {
    var group = {"hosts":{"ack_down":0,"ack_unreachable":0,
                          "down":0, "pending":0, "unreachable":0,"up":0,
                          "downtime_down":0,"downtime_unreachable":0,"downtime_up":0,
                          "plain_down":0,"plain_pending":0,"plain_unreachable":0,"plain_up":0},
                 "services":{"ack_critical":0,"ack_unknown":0,"ack_warning":0,
                             "critical":0, "unknown":1,"warning":0, "ok":1,"pending":0,
                             "downtime_critical":0,"downtime_ok":0,"downtime_unknown":1,"downtime_warning":0,
                             "plain_critical":0,"plain_ok":1,"plain_pending":0,"plain_unknown":0,"plain_warning":0
                            }};

    var res = TP.get_group_status({
        group:          group,
        incl_ack:       false,
        incl_downtimes: true,
        incl_svc:       true,
        incl_hst:       false
    });
    //diag(Ext.JSON.encode(res));
    if(res.state != 3) {
        throw Error("res state failed: expected 3 got "+res.state);
    }
    if(res.acknowledged != false) {
        throw Error("res acknowledged failed: expected false got "+res.acknowledged);
    }
    if(res.downtime != false) {
        throw Error("res downtime failed: expected true got "+res.downtime);
    }
    if(res.hostProblem != false) {
        throw Error("res hostProblem failed: expected false got "+res.hostProblem);
    }
    return 1;
}

function test_timeframe2seconds() {
    var val;
    val = TP.timeframe2seconds('24h');
    if(val != 86400) {
        throw Error("timeframe2seconds expected 86400: got "+val);
    }
    val = TP.timeframe2seconds('12345');
    if(val != 12345) {
        throw Error("timeframe2seconds expected 12345: got "+val);
    }
    val = TP.timeframe2seconds('3m');
    if(val != 180) {
        throw Error("timeframe2seconds expected 180: got "+val);
    }

    // not parsed, fallback to 1hour
    val = TP.timeframe2seconds('3abc');
    if(val != 3600) {
        throw Error("timeframe2seconds expected 3600: got "+val);
    }
    return 1;
}

// issue #1472: two *.js menus whose first function shares a name must each
// resolve to their own body. The panorama page embeds every menu in its own
// IIFE and stores the entry function in _thruk_action_menus[id]. Inject two
// colliding menus with the same pattern the page emits and drive the real
// resolver. A function declaration inside the IIFE is only reachable through
// the `return <fn>` capture, so this fails if that capture is missing.
function test_action_menu_js_collision() {
    if(typeof _thruk_action_menus != 'object' || typeof action_menu_items != 'object') {
        throw Error("action menu globals not present on the panorama page");
    }
    _thruk_action_menus['_tcm_m1'] = (function() {
        function js_collision(d) { return({"label": "menu_aa"}); }
        return js_collision;
    })();
    _thruk_action_menus['_tcm_m2'] = (function() {
        function js_collision(d) { return({"label": "menu_bz"}); }
        return js_collision;
    })();
    action_menu_items.push({name: '_tcm_m1', type: 'js', function: 'js_collision', id: '_tcm_m1'});
    action_menu_items.push({name: '_tcm_m2', type: 'js', function: 'js_collision', id: '_tcm_m2'});
    var panel = { tab: {}, xdata: { backends: ['x'] } };
    var m1, m2;
    try {
        m1 = TP.parseActionMenuItemsStr('_tcm_m1', '', panel, '', {}, true, null, null);
        m2 = TP.parseActionMenuItemsStr('_tcm_m2', '', panel, '', {}, true, null, null);
    } finally {
        delete _thruk_action_menus['_tcm_m1'];
        delete _thruk_action_menus['_tcm_m2'];
        action_menu_items.pop();
        action_menu_items.pop();
    }
    if(!m1 || m1.label != 'menu_aa') {
        throw Error("colliding menu m1 resolved to wrong body: "+Ext.JSON.encode(m1));
    }
    if(!m2 || m2.label != 'menu_bz') {
        throw Error("colliding menu m2 resolved to wrong body: "+Ext.JSON.encode(m2));
    }
    return 1;
}

// issue #1281: the tab may be destroyed while the status request is in
// flight. The callback must then reset the running flags (with the captured
// id) and must not throw, otherwise the flag stays true and no later refresh
// of the tab or its sub-dashboards runs until a page reload.
function test_icon_status_tab_removed() {
    var tab_id = 'pantab_tst_removed';
    var sub_id = 'pantab_tst_sub';
    var panel  = { id: 'pntst_panel1', xdata: {general: {dashboard: sub_id}} };
    var subtab = { id: sub_id, rendered: false, window_ids: [], xdata: {state_type: 'soft'} };
    var tab = {
        id:          tab_id,
        rendered:    true,
        window_ids:  [panel.id],
        xdata:       { state_type: 'soft' }
    };
    tab.getAllSubDashboards    = TP.Pantab.prototype.getAllSubDashboards;
    subtab.getAllSubDashboards = TP.Pantab.prototype.getAllSubDashboards;
    var unmaskCalled = false, callbackCalled = false;
    var origAjax       = Ext.Ajax.request;
    var origStatusReq  = TP.getStatusReq;
    var origBackends   = TP.getActiveBackendsPanel;
    var savedRunning   = TP.iconUpdateRunning;
    try {
        Ext.ComponentManager.register(panel);
        Ext.ComponentManager.register(subtab);
        Ext.ComponentManager.register(tab);
        TP.getStatusReq = function() {
            return({req: {filter: {}, hosts: {}, hostgroups: {}, services: {}, servicegroups: {}, has_long_plugin_output: false},
                    ref:  {filter: {}, hosts: {}, hostgroups: {}, services: {}, servicegroups: {}, sites: {}, dashboards: {}}});
        };
        TP.getActiveBackendsPanel = function() { return ''; };
        TP.iconUpdateRunning      = {};
        // remove the tab and its hidden sub-dashboard tab while the request is in flight
        Ext.Ajax.request = function(options) {
            Ext.ComponentManager.unregister(tab);
            Ext.ComponentManager.unregister(subtab);
            options.callback(null, true, {status: 200, responseText: JSON.stringify({data: {sub: {[sub_id]: {}}}})});
        };
        try {
            TP.updateAllIconsBulkDo(tab, undefined, undefined,
                {unmask: function() { unmaskCalled = true; }},
                function() { callbackCalled = true; });
        } catch(err) {
            return 0; // callback must not throw for a destroyed tab
        }
        if(Ext.getCmp(tab_id) !== undefined) { return 0; } // precondition
        if(TP.iconUpdateRunning[tab_id] !== false) { return 0; }
        if(TP.iconUpdateRunning[sub_id] !== false) { return 0; }
        if(!unmaskCalled)   { return 0; }
        if(!callbackCalled) { return 0; }
    } finally {
        Ext.Ajax.request          = origAjax;
        TP.getStatusReq           = origStatusReq;
        TP.getActiveBackendsPanel = origBackends;
        TP.iconUpdateRunning      = savedRunning;
        Ext.ComponentManager.unregister(panel);
        Ext.ComponentManager.unregister(subtab);
        Ext.ComponentManager.unregister(tab);
    }
    return 1;
}

// sub-dashboard status data must be requested once per refresh (in the last
// bucket). Resetting the bucket to an array makes the later buckets have no
// id, so their status request carries the sub-dashboard data again.
function test_icon_status_sub_requested_once() {
    var tab_id = 'pantab_tst_buckets';
    var ids    = [];
    var panels = {};
    for(var nr = 0; nr < 61; nr++) {
        ids.push('pntst_p'+nr);
        panels['pntst_p'+nr] = { id: 'pntst_p'+nr, xdata: {general: {host: 'hst_'+nr}} };
    }
    var tab = {
        id:          tab_id,
        rendered:    true,
        window_ids:  ids,
        xdata:       { state_type: 'soft' }
    };
    tab.getAllSubDashboards = TP.Pantab.prototype.getAllSubDashboards;
    var requests = [];
    var origAjax      = Ext.Ajax.request;
    var origBackends  = TP.getActiveBackendsPanel;
    var savedRunning  = TP.iconUpdateRunning;
    var hasThrukState = typeof thrukState == 'object';
    var savedFocus    = hasThrukState ? thrukState.lastPageFocus : undefined;
    try {
        for(var key in panels) { Ext.ComponentManager.register(panels[key]); }
        TP.iconUpdateRunning      = {};
        if(hasThrukState) { thrukState.lastPageFocus = Date.now(); }
        TP.getActiveBackendsPanel = function() { return ''; };
        Ext.Ajax.request = function(options) { requests.push(options.params); };
        TP.updateAllIconsDo(tab);
        // 61 panels -> buckets of 20, 20, 20 and 1; only the last carries the sub data
        if(requests.length != 4) { throw Error("expected 4 buckets, got "+requests.length); }
        var withSub = 0;
        for(var x = 0; x < requests.length; x++) {
            if(requests[x].sub !== undefined) { withSub++; }
        }
        if(withSub != 1) { return 0; }
        if(requests[3].sub !== '{}') { return 0; }
    } finally {
        for(var key2 in panels) { Ext.ComponentManager.unregister(panels[key2]); }
        Ext.Ajax.request          = origAjax;
        TP.getActiveBackendsPanel = origBackends;
        TP.iconUpdateRunning      = savedRunning;
        if(hasThrukState) { thrukState.lastPageFocus = savedFocus; }
    }
    return 1;
}

function test_render_plugin_output_backslashes() {
    // the long plugin output becomes a javascript string in an inline click handler, a backslash must stay a backslash there
    var text;
    var output = 'C:\\temp \\x3cb\\x3e \\u003ci\\u003e \\';
    var div    = document.createElement('div');
    div.innerHTML = TP.render_plugin_output('OK', {}, { data: { has_been_checked: 1, long_plugin_output: output+'\\nline 2' } });
    var fn = new Function('Ext', div.firstChild.getAttribute('onclick'));
    fn({ Msg: { alert: function(title, msg) { text = msg; } } });
    if(text != output+'<br>line 2') {
        throw Error("render_plugin_output expected "+output+"<br>line 2: got "+text);
    }
    return 1;
}
