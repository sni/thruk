Ext.define('TP.PanletUrl', {
    extend: 'TP.Panlet',

    title: 'url panlet',
    height: 220,
    width:  440,
    initComponent: function() {
        var panel = this;
        panel.callParent();
        panel.noChangeUrlParams = true;
        panel.xdata.url      = '';
        panel.xdata.zoom     = '';
        panel.xdata.selector = '';
        panel.xdata.keepcss  = true;
        panel.reloadOnSiteChanges = true;
        panel.xdata.showborder = true;

        panel.loader = {
            autoLoad: false,
            renderer: function(loader, response, active) {
                // nothing to render here, the callback does that. renderer 'data' would eval() the response first
                return true;
            },
            scope:    panel,
            ajaxOptions: { method: 'GET' },
            callback: function(This, success, response, options) {
                This.loading = false;
                window.clearTimeout(TP.timeouts['timeout_' + panel.id + '_refresh']);
                var html;
                if(response.status == 200) {
                    /* markup only if the server sent a html page to display, downloads, json and all other types are shown as escaped text */
                    var text        = response.responseText;
                    var contentType = response.getResponseHeader('Content-Type')        || '';
                    var disposition = response.getResponseHeader('Content-Disposition') || '';
                    if(!contentType.match(/^\s*(text\/html|application\/xhtml\+xml)\s*(;|$)/i) || disposition.match(/^\s*attachment/i)) {
                        text = '<pre>'+Ext.String.htmlEncode(text)+'<\/pre>';
                    }
                    /* should we pick only a part of the page */
                    var el;
                    if(panel.xdata.selector != '') {
                        /* create pseudo window to render html */
                        el    = new Ext.window.Window({html: text, x: -10000, y: -10000}).show();
                        var q = el.body.select(panel.xdata.selector).elements[0];
                        if(q == undefined) {
                            html = 'ERROR: selector not found';
                        } else {
                            html = q.outerHTML;
                        }
                    } else {
                        html  = text;
                    }

                    var head = '';
                    /* keep css links */
                    if(panel.xdata.keepcss && panel.xdata.selector != '') {
                        el.body.select('LINK').each(function(el) {
                            if(!el.dom.outerHTML.match(/class="maintheme"/)) {
                                head = head + el.dom.outerHTML;
                            }
                        });
                        head = '<head>' + head + '<\/head>';
                    }
                    html = '<html style="overflow-x:hidden; overflow-y: hidden;">' + head + '<body>' + html + '<\/body><\/html>';
                    if(el != undefined) {
                        el.destroy();
                    }
                } else {
                    html = 'ERROR: request failed with status: ' + response.status;
                    TP.log('['+panel.id+'] '+html);
                    debug(response);
                }

                /* replace iframe content */
                var iframe;
                try {
                    iframe = panel.iframe.getEl().dom;
                } catch(err) {
                    TP.logError(This.id, "iframeNotFoundException", err);
                }

                if(iframe && (iframe.contentWindow || iframe.contentDocument)) {
                    var ifrm = (iframe.contentWindow) ? iframe.contentWindow : (iframe.contentDocument.document) ? iframe.contentDocument.document : iframe.contentDocument;
                    try {
                        if(ifrm && ifrm.document) {
                            ifrm.document.open();
                            ifrm.document.write(html);
                            ifrm.document.close();
                        } else {
                            panel.setBlankAndRefreshLater(iframe);
                        }
                    } catch(err) {
                        TP.logError(This.id, "iframeOpenException", err);
                        /* first reload after changing from external to internal url does not work*/
                        panel.setBlankAndRefreshLater(iframe);
                    }
                }
                panel.adjustBodyStyle();
            }
        };

        panel.setBlankAndRefreshLater = function(iframe) {
            iframe.src = 'about:blank';
            TP.timeouts['timeout_' + panel.id + '_refresh'] = window.setTimeout(Ext.bind(panel.refreshHandler, panel, []), 1000);
        };

        panel.iframeErrorHandler = function(evt) {
            if(TP.isUnloading) { return; }
            evt = (evt) ? evt : ((window.event) ? event : null);
            var iframe = evt.target;
            var ifrm   = (iframe.contentWindow) ? iframe.contentWindow : (iframe.contentDocument.document) ? iframe.contentDocument.document : iframe.contentDocument;
            TP.log('['+panel.id+'] iframeErrorHandler, error on '+iframe.src);
            ifrm.document.open();
            ifrm.document.write("<style type='text/css'>body {background: white;}<\/style><span style='color: red; font-weight:bold;'>failed to load: " + iframe.src+"<\/span><br>due to javascripts cross domain policy, the exact error cannot be determinced.<br>possible causes:<ul><li>Server does not respond<\/li><li>Trying to access http url from https dashboard.<\/li><\/ul>");
            ifrm.document.close();
        };

        panel.reloads = 0;
        panel.refreshHandler = function() {
            TP.log('['+panel.id+'] refreshHandler("'+panel.xdata.url+'")');
            panel.reloads++;
            /* remove and replace complete iframe object to prevent memory leaks */
            if(panel.reloads > 20) {
                panel.reloads = 0;
                panel.addIframe();
                window.clearTimeout(TP.timeouts['timeout_' + panel.id + '_refresh']);
                TP.timeouts['timeout_' + panel.id + '_refresh'] = window.setTimeout(Ext.bind(panel.refreshHandler, panel, []), 3000);
            }
            if(!TP.isSameOrigin(window.location, TP.getLocationObject(panel.xdata.url))) {
                /* set external url as src */
                var iframeObj = panel.iframe.getEl();
                if(iframeObj && iframeObj.dom) {
                    /* anything else, ex.: a javascript: url, would run as script of the dashboard page */
                    if(!TP.isHttpUrl(panel.xdata.url)) {
                        TP.log('['+panel.id+'] refreshHandler: refusing to load non http(s) url');
                        iframeObj.dom.src = 'about:blank';
                        return;
                    }
                    iframeObj.dom.onerror = panel.iframeErrorHandler;
                    iframeObj.dom.src     = Ext.urlAppend(panel.xdata.url, '_dc='+Ext.Date.now());
                    TP.log('['+panel.id+'] refreshHandler: set iframe url '+iframeObj.dom.src);
                }
            } else {
                TP.defaultSiteRefreshHandler(panel);
            }
        };
        panel.manualRefresh = function() {
            TP.log('['+panel.id+'] manualRefresh');
            panel.body.mask('Loading...');
            panel.refreshHandler();
        };

        panel.addIframe = function() {
            if(panel.gearitem) { return; }
            panel.removeAll(true);
            /* url content should be in an iframe */
            panel.iframe = panel.add({
                xtype : 'component',
                autoEl : {
                    tag : 'iframe',
                    src : '',
                    style: {
                        border: 0
                    }
                },
                listeners: {
                    load: {
                        element: 'el',
                        fn: function () {
                            TP.log('['+panel.id+'] loaded');
                            window.clearTimeout(TP.timeouts['timeout_' + panel.id + '_refresh']);
                            panel.adjustBodyStyle();
                            panel.unmask();
                            panel.body.unmask();
                        }
                    },
                    exception: {
                        element: 'el',
                        fn: function () {
                            panel.unmask();
                            panel.body.unmask();
                        }
                    }
                }
            });
        };
        panel.addIframe();

        /* auto load when url is set */
        panel.addListener('afterrender', function() {
            if(panel.xdata.url == '' || panel.xdata.url == 'about:blank') {
                panel.gearHandler();
            } else {
                panel.refreshHandler();
            }
        });

        /* sometime initial url doesn't work */
        panel.formUpdatedCallback = function(panel) {
            TP.timeouts['timeout_' + panel.id + '_refresh'] = window.setTimeout(Ext.bind(panel.refreshHandler, panel, []), 1000);
        };
    },

    adjustBodyStyle: function() {
        var panel = this;
        if(!panel || !panel.iframe || !panel.iframe.el || !panel.iframe.el.dom) { return; }
        var iframeObj = panel.iframe.el.dom;
        try {
            if(panel.xdata.zoom) {
                iframeObj.style.transform       = "scale("+panel.xdata.zoom+")";
                iframeObj.style.width           = 100 / panel.xdata.zoom +"%";
                iframeObj.style.height          = 100 / panel.xdata.zoom +"%";
                iframeObj.style.transformOrigin = "top left";
            } else {
                iframeObj.style.transform       = "";
                iframeObj.style.width           = "100%";
                iframeObj.style.height          = "100%";
                iframeObj.style.transformOrigin = "";
            }
        } catch(err) {
            TP.logError(panel.id, "iframe style exception", err);
        }
    },

    setGearItems: function() {
        var panel = this;
        panel.callParent();
        panel.addGearItems([{
            fieldLabel: 'URL',
            xtype:      'textfield',
            name:       'url',
            emptyText:  'target url, ex.: http://thruk.org/ or relative url',
            listeners: {
                change: function(This, newV, oldV, eOpts) {
                    var pan = This.up('panel');
                    var sel = pan.items.getAt(4);
                    var css = pan.items.getAt(6);
                    if(!TP.isSameOrigin(window.location, TP.getLocationObject(newV))) {
                        sel.emptyText = "css selector only supported for internal urls";
                        sel.setValue("");
                        sel.disable();
                        css.disable();
                    } else {
                        sel.emptyText = " ";
                        sel.enable();
                        css.enable();
                        var old = sel.getValue();
                        sel.setValue("");
                        sel.setValue(old);
                    }
                }
            }
        }, {
            fieldLabel: 'CSS Selector',
            xtype:      'textfield',
            name:       'selector',
            emptyText:  'optional css selector, ex.: DIV#id_of_element'
        }, {
            fieldLabel: 'Scale / Zoom',
            xtype:      'numberfield',
            maxValue:    100,
            minValue:    0.10,
            step:        0.1,
            name:       'zoom',
            emptyText:  'scale or zoom, default is 1 (ex.: 0.5 scales the page to 50%)'
        }, {
            fieldLabel: 'Keep CSS',
            xtype:      'checkbox',
            name:       'keepcss'
        }, {
            fieldLabel: 'Show Border',
            xtype:      'checkbox',
            name:       'showborder'
        }]);
    }
});
