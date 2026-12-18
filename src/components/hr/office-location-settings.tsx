"use client";

import { Crosshair, ExternalLink, Loader2, MapPin } from "lucide-react";
import { useState, useTransition } from "react";
import { toast } from "sonner";

import { ConfirmDialog } from "@/components/app/confirm-dialog";
import { EmptyState } from "@/components/app/page-header";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { saveOfficeLocation, setOfficeLocationActive } from "@/lib/actions/geofence";
import { DEFAULT_RADIUS_M, MAX_RADIUS_M, MIN_RADIUS_M, type OfficeLocation } from "@/lib/hr/geofence";

const mapUrl = (lat: number | string, lng: number | string) => `https://www.google.com/maps?q=${encodeURIComponent(`${lat},${lng}`)}`;

/**
 * Super admin office settings: one active office (name, coordinates, radius).
 * Saving edits the active office; with none active it adds a new one. Older
 * offices stay listed and can be made active again. Nothing here enforces
 * the geofence.
 */
export function OfficeLocationSettings({ offices }: { offices: OfficeLocation[] }) {
  const active = offices.find((o) => o.isActive) ?? null;
  const [pending, startTransition] = useTransition();
  const [locating, setLocating] = useState(false);
  const [name, setName] = useState(active?.name ?? "");
  const [latitude, setLatitude] = useState(active ? String(active.latitude) : "");
  const [longitude, setLongitude] = useState(active ? String(active.longitude) : "");
  const [radius, setRadius] = useState(String(active?.radiusM ?? DEFAULT_RADIUS_M));
  const [toggling, setToggling] = useState<OfficeLocation | null>(null);

  function fillCurrentPosition() {
    if (!("geolocation" in navigator)) {
      toast.error("This browser cannot share its location. Enter the coordinates instead.");
      return;
    }
    setLocating(true);
    // One reading, only when asked; nothing is tracked.
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        setLocating(false);
        setLatitude(pos.coords.latitude.toFixed(6));
        setLongitude(pos.coords.longitude.toFixed(6));
        toast.success(`Position filled in (accurate to about ${Math.round(pos.coords.accuracy)} m). Check it on the map before saving.`);
      },
      (err) => {
        setLocating(false);
        toast.error(err.code === err.PERMISSION_DENIED ? "Location permission was denied. Enter the coordinates instead." : "Could not get the current position. Enter the coordinates instead.");
      },
      { enableHighAccuracy: true, timeout: 15000, maximumAge: 0 },
    );
  }

  function save() {
    startTransition(async () => {
      const r = await saveOfficeLocation({ name, latitude, longitude, radiusM: radius }, active?.id);
      if (r.ok) toast.success(active ? "Office updated." : "Office added and made active.");
      else toast.error(r.error);
    });
  }

  const canMap = latitude.trim() !== "" && longitude.trim() !== "" && Number.isFinite(Number(latitude)) && Number.isFinite(Number(longitude));

  return (
    <div className="grid gap-6">
      <form
        className="grid gap-4"
        onSubmit={(e) => {
          e.preventDefault();
          save();
        }}
      >
        <p className="text-sm text-muted-foreground">
          {active ? `Editing the active office, ${active.name}.` : "No office is active. Saving adds one and makes it active."}
        </p>
        <div className="grid gap-1.5">
          <Label htmlFor="office-name">Office name</Label>
          <Input id="office-name" value={name} onChange={(e) => setName(e.target.value)} maxLength={120} className="h-9" required />
        </div>
        <div className="grid gap-4 sm:grid-cols-2">
          <div className="grid gap-1.5">
            <Label htmlFor="office-lat">Latitude</Label>
            <Input id="office-lat" inputMode="decimal" value={latitude} onChange={(e) => setLatitude(e.target.value)} placeholder="12.971599" className="h-9 tabular-nums" required />
          </div>
          <div className="grid gap-1.5">
            <Label htmlFor="office-lng">Longitude</Label>
            <Input id="office-lng" inputMode="decimal" value={longitude} onChange={(e) => setLongitude(e.target.value)} placeholder="77.594566" className="h-9 tabular-nums" required />
          </div>
        </div>
        <div className="flex flex-wrap items-center gap-3">
          <Button type="button" variant="outline" onClick={fillCurrentPosition} disabled={locating || pending}>
            {locating ? <Loader2 className="animate-spin" aria-hidden="true" /> : <Crosshair aria-hidden="true" />}
            Use my current position
          </Button>
          {canMap ? (
            <a href={mapUrl(latitude.trim(), longitude.trim())} target="_blank" rel="noopener noreferrer" className="inline-flex items-center gap-1 text-sm underline-offset-4 hover:underline">
              Check on the map <ExternalLink className="size-3.5" aria-hidden="true" />
            </a>
          ) : null}
        </div>
        <div className="grid gap-1.5 sm:max-w-48">
          <Label htmlFor="office-radius">Radius (metres)</Label>
          <Input id="office-radius" type="number" min={MIN_RADIUS_M} max={MAX_RADIUS_M} step={1} value={radius} onChange={(e) => setRadius(e.target.value)} className="h-9 tabular-nums" required />
          <p className="text-xs text-muted-foreground">
            Default {DEFAULT_RADIUS_M} m; {MIN_RADIUS_M} to {MAX_RADIUS_M} m.
          </p>
        </div>
        <div>
          <Button type="submit" disabled={pending || name.trim().length < 2 || !canMap}>
            {pending ? <Loader2 className="animate-spin" aria-hidden="true" /> : null}
            {active ? "Save office" : "Add office"}
          </Button>
        </div>
      </form>

      {offices.length === 0 ? (
        <EmptyState icon={MapPin} title="No office yet" description="Add the office above. Check-in is not restricted by location until geofencing is switched on." />
      ) : (
        <Table>
          <TableHeader>
            <TableRow>
              <TableHead>Office</TableHead>
              <TableHead>Coordinates</TableHead>
              <TableHead>Radius</TableHead>
              <TableHead>Status</TableHead>
              <TableHead className="w-0" />
            </TableRow>
          </TableHeader>
          <TableBody>
            {offices.map((o) => (
              <TableRow key={o.id} className={o.isActive ? undefined : "text-muted-foreground"}>
                <TableCell className="font-medium">{o.name}</TableCell>
                <TableCell className="whitespace-nowrap tabular-nums">
                  <a href={mapUrl(o.latitude, o.longitude)} target="_blank" rel="noopener noreferrer" className="underline-offset-4 hover:underline">
                    {o.latitude.toFixed(6)}, {o.longitude.toFixed(6)}
                  </a>
                </TableCell>
                <TableCell className="tabular-nums">{o.radiusM} m</TableCell>
                <TableCell>{o.isActive ? "Active" : "Inactive"}</TableCell>
                <TableCell>
                  <Button size="sm" variant="ghost" onClick={() => setToggling(o)} disabled={pending}>
                    {o.isActive ? "Deactivate" : "Make active"}
                  </Button>
                </TableCell>
              </TableRow>
            ))}
          </TableBody>
        </Table>
      )}

      <ConfirmDialog
        open={toggling !== null}
        onOpenChange={(o) => !o && setToggling(null)}
        title={toggling ? (toggling.isActive ? `Deactivate ${toggling.name}?` : `Make ${toggling.name} the active office?`) : ""}
        description={
          toggling?.isActive
            ? "No office will be active. Once geofencing is switched on, office check-ins need an active office."
            : "Only one office can be active, so any other office is deactivated."
        }
        confirmLabel={toggling?.isActive ? "Deactivate" : "Make active"}
        pending={pending}
        onConfirm={() =>
          startTransition(async () => {
            const r = await setOfficeLocationActive(toggling!.id, !toggling!.isActive);
            if (r.ok) toast.success(toggling!.isActive ? "Office deactivated." : "Office is now active.");
            else toast.error(r.error);
            setToggling(null);
          })
        }
      />
    </div>
  );
}
