// Cannonball menu: new run, continue, abandon, GPS. Calls cannonball_main.
angular.module('beamng.apps')
.directive('cannonballMenu', [function () {
  function lua(cmd) { bngApi.engineLua('extensions.load("cannonball_main"); ' + cmd); }
  function luaStr(s) { return '"' + String(s).replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"'; }
  return {
    template:
      '<div style="color:#fff;background:rgba(0,0,0,0.65);padding:8px;border-radius:4px;font-size:13px;' +
      'height:100%;box-sizing:border-box;overflow-y:auto;">' +
      '  <div style="font-weight:bold;font-size:15px;margin-bottom:4px;">Cannonball</div>' +
      '  <div ng-if="v.compatibility" style="color:#ffb74d;margin-bottom:4px;">{{v.compatibility}}</div>' +
      '  <div ng-if="active()">' +
      '    <div>Run: {{v.name}} ({{v.status}})</div>' +
      '    <div>Leg {{v.leg}} of {{v.legs}}</div>' +
      '    <div ng-if="v.preset">Rules: {{v.preset}}<span ng-if="v.board"> &middot; {{v.board.board}}</span></div>' +
      '    <div ng-if="v.board && v.board.reasons.length" style="font-size:11px;opacity:0.8;">{{v.board.reasons.join(", ")}}</div>' +
      '    <button ng-click="gps()" style="width:100%;margin-top:4px;">Set GPS for this leg</button>' +
      '    <button ng-click="call(\'uiRepair()\')" style="width:49%;margin-top:4px;">Repair / tow</button>' +
      '    <button ng-click="call(v.fuel && v.fuel.refueling ? \'uiStopRefuel()\' : \'uiRefuel()\')" style="width:49%;">' +
      '      {{v.fuel && v.fuel.refueling ? "Stop refueling" : "Refuel"}}</button>' +
      '    <button ng-click="call(\'uiLights(\' + (!lightsOff) + \')\'); lightsOff = !lightsOff" style="width:100%;">' +
      '      {{lightsOff ? "Lights back on" : "Kill lights"}}</button>' +
      '    <div ng-repeat="m in v.messages.slice(-3)" style="font-size:11px;color:#ffe082;">{{m.text}}</div>' +
      '    <div ng-if="v.preset === \'Arcade\'" style="margin-top:4px;">Slots: ' +
      '      <span ng-repeat="n in [1,2,3]"><button ng-click="call(\'uiSaveSlot(\' + n + \')\')">Save {{n}}</button>' +
      '      <button ng-click="call(\'uiLoadSlot(\' + n + \')\')">Load {{n}}</button></span></div>' +
      '    <button ng-click="abandon()" style="width:100%;margin-top:4px;">Abandon run</button>' +
      '  </div>' +
      '  <div ng-if="!active()">' +
      '    <button ng-click="cont()" style="width:100%;">Continue last run</button>' +
      '    <div style="margin-top:6px;font-weight:bold;">New run</div>' +
      '    <label>Challenge <select ng-model="form.challenge">' +
      '      <option value="c2c">Cannonball (NYC to Redondo Beach)</option>' +
      '      <option value="c2c2c">C2C2C (there and back)</option>' +
      '      <option value="reverse">Reverse Cannonball</option>' +
      '      <option value="test_city">Test: Manhattan streets (3 km)</option>' +
      '      <option value="test_bridge">Test: George Washington Bridge</option>' +
      '      <option value="test_overpass">Test: I-95 overpasses</option>' +
      '    </select></label><br/>' +
      '    <label>Preset <select ng-model="form.preset">' +
      '      <option value="arcade">Arcade</option><option value="standard">Standard</option>' +
      '      <option value="ironman">Iron Man</option></select></label><br/>' +
      '    <label>Start date <input ng-model="form.startDate" placeholder="YYYY-MM-DD" style="width:100px;"/></label><br/>' +
      '    <label>Start time <input ng-model="form.startTime" placeholder="HH:MM" style="width:60px;"/></label><br/>' +
      '    <label>Planned avg mph <input type="number" ng-model="form.avgMph" style="width:60px;"/></label><br/>' +
      '    <label><input type="checkbox" ng-model="form.aggressivePolice"/> Aggressive police</label><br/>' +
      '    <div style="margin-top:4px;font-weight:bold;">Countermeasures (locked at launch)</div>' +
      '    <label ng-repeat="c in gear" style="display:block;font-size:11px;">' +
      '      <input type="checkbox" ng-model="c.on"/> {{c.name}} ({{c.kg}} kg{{c.roof ? ", roof" : ""}})</label>' +
      '    <button ng-click="start()" style="width:100%;margin-top:4px;">Stage run here</button>' +
      '    <div style="font-size:11px;opacity:0.8;">Drive to the start zone first (or use the Debug app). ' +
      '      The clock starts when you leave the zone.</div>' +
      '  </div>' +
      '  <button ng-if="v.status === \'finished\' || v.status === \'ended\'" ng-click="call(\'uiExport()\')" ' +
      '    style="width:100%;margin-top:4px;">Export run file</button>' +
      '  <div style="margin-top:6px;font-size:11px;opacity:0.8;" ng-repeat="t in v.toasts.slice(-3)">{{t.text}}</div>' +
      '  <div style="margin-top:6px;font-size:10px;opacity:0.6;">A game, not a guide: never speed on real roads. ' +
      '    Map data &copy; OpenStreetMap contributors. See CREDITS.md.</div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    link: function (scope) {
      scope.v = {};
      var today = new Date();
      scope.form = {
        challenge: 'c2c', preset: 'standard', startTime: '06:00', avgMph: 85, aggressivePolice: false,
        startDate: today.getFullYear() + '-' + ('0' + (today.getMonth() + 1)).slice(-2) + '-' + ('0' + today.getDate()).slice(-2)
      };
      scope.active = function () { return scope.v.status === 'staged' || scope.v.status === 'running'; };
      scope.gear = [
        { id: 'radar_detector', name: 'Radar detector', kg: 0.3 }, { id: 'laser_detector', name: 'Laser detector', kg: 0.4 },
        { id: 'laser_jammer', name: 'Laser jammer', kg: 1.2 }, { id: 'scanner', name: 'Police scanner', kg: 0.8 },
        { id: 'aircraft_tracker', name: 'Aircraft tracker', kg: 0.5 }, { id: 'cb_radio', name: 'CB radio', kg: 1.5, roof: true },
        { id: 'light_kill', name: 'Light kill switches', kg: 0.2 }, { id: 'plate_cover', name: 'Plate cover', kg: 0.3 },
        { id: 'thermal_front', name: 'Thermal camera (front)', kg: 1.5 }, { id: 'night_vision', name: 'Night vision', kg: 1.0 },
        { id: 'spotter', name: 'Spotter binoculars', kg: 0.6 }
      ];
      scope.start = function () {
        var f = angular.copy(scope.form);
        f.countermeasures = scope.gear.filter(function (c) { return c.on; }).map(function (c) { return c.id; });
        lua('cannonball_main.uiNewRun(' + luaStr(JSON.stringify(f)) + ')');
      };
      scope.cont = function () { lua('cannonball_main.uiContinue()'); };
      scope.abandon = function () { lua('cannonball_main.uiAbandon()'); };
      scope.gps = function () { lua('cannonball_main.uiSetGps()'); };
      scope.call = function (fn) { lua('cannonball_main.' + fn); };
      scope.$on('CannonballState', function (event, data) {
        scope.$evalAsync(function () { scope.v = data || {}; });
      });
      lua('cannonball_main.uiRefresh()');
    }
  };
}]);
