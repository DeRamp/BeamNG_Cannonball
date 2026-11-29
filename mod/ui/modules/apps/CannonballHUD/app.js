// Cannonball HUD. Shows the view that cannonball_main pushes as the
// "CannonballState" UI event (about twice a second). Fields added by later
// systems (fuel, police, markers) are shown only when present.
angular.module('beamng.apps')
.directive('cannonballHud', [function () {
  function pad(n) { return (n < 10 ? '0' : '') + n; }
  function dur(s) {
    if (s === null || s === undefined) { return '--:--:--'; }
    var neg = s < 0; s = Math.round(Math.abs(s));
    return (neg ? '-' : '') + Math.floor(s / 3600) + ':' + pad(Math.floor(s % 3600 / 60)) + ':' + pad(s % 60);
  }
  function miles(m) { return m === null || m === undefined ? '--' : (m / 1609.344).toFixed(m < 160934 ? 1 : 0); }
  function mph(ms) { return ms === null || ms === undefined ? '--' : Math.round(ms * 2.23694); }
  return {
    template:
      '<div class="cb-hud" style="font-family:monospace;color:#fff;background:rgba(0,0,0,0.6);padding:8px;' +
      'border-radius:4px;font-size:13px;line-height:1.45;height:100%;box-sizing:border-box;overflow:hidden;">' +
      '  <div ng-if="v.status === \'none\'">' +
      '    <div style="font-weight:bold;">Cannonball</div>' +
      '    <div>No run. Open the Cannonball menu app to start one.</div>' +
      '    <div ng-if="v.compatibility" style="color:#ffb74d;">{{v.compatibility}}</div>' +
      '  </div>' +
      '  <div ng-if="v.status !== \'none\'">' +
      '    <div style="display:flex;justify-content:space-between;">' +
      '      <span style="font-size:22px;font-weight:bold;">{{dur(v.elapsed)}}</span>' +
      '      <span>{{statusText()}}</span>' +
      '    </div>' +
      '    <div ng-if="v.penalties > 0" style="color:#ff8a65;">incl. {{dur(v.penalties)}} penalties</div>' +
      '    <div>Pace <b>{{dur(v.projectedTotal)}}</b><span ng-if="v.paceEstimate"> (est.)</span>' +
      '      &middot; avg {{v.averageMph ? v.averageMph.toFixed(1) : "--"}} mph</div>' +
      '    <div>Left {{miles(v.left)}} mi &middot; done {{miles(v.distance)}} mi</div>' +
      '    <div>Limit {{mph(v.speedLimitMs)}} mph<span ng-if="v.state"> &middot; {{v.state}}</span>' +
      '      <span ng-if="v.localTime"> &middot; {{v.localTime}} {{v.zone}}</span></div>' +
      '    <div ng-if="v.fuel">Fuel {{(v.fuel.ratio * 100).toFixed(0)}}% &middot; range {{v.fuel.rangeMiles ? v.fuel.rangeMiles.toFixed(0) : "--"}} mi' +
      '      <span ng-if="v.fuel.nextStationMiles"> &middot; next station {{v.fuel.nextStationMiles.toFixed(1)}} mi</span></div>' +
      '    <div ng-if="v.heat !== undefined">Heat {{v.heat.toFixed(0)}}<span ng-if="v.pursuit" style="color:#f44336;"> &middot; PURSUIT</span></div>' +
      '    <div ng-if="v.detector && v.detector.alert" style="color:#ffeb3b;font-weight:bold;">' +
      '      {{v.detector.band}} {{v.detector.strength}} {{v.detector.direction}}</div>' +
      '    <div ng-if="v.policeStop && v.policeStop.phase === \'signal\'" style="color:#f44336;font-weight:bold;">' +
      '      POLICE: pull over ({{v.policeStop.left.toFixed(0)}} s)</div>' +
      '    <div ng-if="v.policeStop && v.policeStop.phase === \'ticket\'" style="color:#90caf9;">Ticket: {{dur(v.policeStop.left)}} left</div>' +
      '    <div ng-if="v.pursuit" style="color:#f44336;">Pursuer {{v.pursuit.gap.toFixed(0)}} m behind</div>' +
      '    <div ng-if="v.weather" style="opacity:0.8;">{{v.weather}}</div>' +
      '    <div ng-if="v.repair" style="color:#90caf9;">Repairing: {{dur(v.repair.left)}} left</div>' +
      '    <div ng-if="v.marker" style="color:#a5d6a7;">{{v.marker}}</div>' +
      '    <div ng-if="v.offCorridor" style="color:#ffb74d;">Off the prepared corridor</div>' +
      '    <div ng-if="!v.verified" style="color:#ff8a65;">Unverified (clock check)</div>' +
      '    <div ng-if="v.debug" style="color:#ce93d8;">DEBUG run (unranked)</div>' +
      '    <div ng-if="v.compatibility" style="color:#ffb74d;">{{v.compatibility}}</div>' +
      '  </div>' +
      '</div>',
    replace: true,
    restrict: 'EA',
    link: function (scope) {
      scope.v = { status: 'none' };
      scope.dur = dur; scope.miles = miles; scope.mph = mph;
      scope.statusText = function () {
        var s = scope.v.status;
        if (s === 'staged') { return 'At the start'; }
        if (s === 'running') { return scope.v.name || 'Running'; }
        if (s === 'finished') { return 'FINISHED'; }
        if (s === 'ended') { return 'Over: ' + (scope.v.endReason || ''); }
        return s;
      };
      scope.$on('CannonballState', function (event, data) {
        scope.$evalAsync(function () { scope.v = data || { status: 'none' }; });
      });
      bngApi.engineLua('extensions.load("cannonball_main"); cannonball_main.uiRefresh()');
    }
  };
}]);
