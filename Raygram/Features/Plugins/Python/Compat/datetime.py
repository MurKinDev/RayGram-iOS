"""Small datetime module compatible with typical exteraGram plugins."""
from browser import window

MINYEAR = 1
MAXYEAR = 9999


class timedelta:
    def __init__(self, days=0, seconds=0, microseconds=0, milliseconds=0, minutes=0, hours=0, weeks=0):
        total = (days * 86400 + seconds + minutes * 60 + hours * 3600 + weeks * 604800) * 1000000
        total += microseconds + milliseconds * 1000
        sign = -1 if total < 0 else 1
        total = abs(total)
        micro = total % 1000000
        total //= 1000000
        sec = total % 86400
        day = total // 86400
        if sign < 0:
            micro = 0 if micro == 0 else 1000000 - micro
            sec = -sec if micro else -sec
            # Re-normalize negative timedelta to Python's days/seconds/microseconds form.
            total_abs = abs(int((days * 86400 + seconds + minutes * 60 + hours * 3600 + weeks * 604800) * 1000000 + microseconds + milliseconds * 1000))
            day = -(total_abs // (86400 * 1000000))
            rem = total_abs % (86400 * 1000000)
            sec = rem // 1000000
            micro = rem % 1000000
            self.days = day
            self.seconds = sec
            self.microseconds = micro
        else:
            self.days = day
            self.seconds = sec
            self.microseconds = micro

    @classmethod
    def _from_microseconds(cls, total):
        return cls(microseconds=total)

    def _total_microseconds(self):
        return (self.days * 86400 + self.seconds) * 1000000 + self.microseconds

    def total_seconds(self):
        return self._total_microseconds() / 1000000.0

    def __add__(self, other):
        if isinstance(other, timedelta):
            return timedelta(microseconds=self._total_microseconds() + other._total_microseconds())
        return NotImplemented

    def __sub__(self, other):
        if isinstance(other, timedelta):
            return timedelta(microseconds=self._total_microseconds() - other._total_microseconds())
        return NotImplemented

    def __neg__(self):
        return timedelta(microseconds=-self._total_microseconds())

    def __mul__(self, value):
        return timedelta(microseconds=self._total_microseconds() * value)

    def __rmul__(self, value):
        return self.__mul__(value)

    def __eq__(self, other):
        return isinstance(other, timedelta) and self._total_microseconds() == other._total_microseconds()

    def __lt__(self, other):
        return isinstance(other, timedelta) and self._total_microseconds() < other._total_microseconds()

    def __le__(self, other):
        return self == other or self < other

    def __repr__(self):
        return "datetime.timedelta(days=%d, seconds=%d, microseconds=%d)" % (self.days, self.seconds, self.microseconds)

    def __str__(self):
        total = self._total_microseconds()
        sign = "-" if total < 0 else ""
        total = abs(total)
        days = total // (86400 * 1000000)
        total %= 86400 * 1000000
        hours = total // (3600 * 1000000)
        total %= 3600 * 1000000
        minutes = total // (60 * 1000000)
        total %= 60 * 1000000
        seconds = total // 1000000
        micro = total % 1000000
        text = "%s%d:%02d:%02d" % (sign, hours, minutes, seconds)
        if micro:
            text += ".%06d" % micro
        if days:
            text = ("%d day%s, " % (days, "" if days == 1 else "s")) + text
        return text


class timezone(timedelta):
    def __init__(self, offset=timedelta(0), name=None):
        self._offset = offset if isinstance(offset, timedelta) else timedelta(seconds=offset)
        super().__init__(microseconds=self._offset._total_microseconds())
        self._name = name

    def utcoffset(self, dt=None):
        return self._offset

    def tzname(self, dt=None):
        return self._name or "UTC" + ("+%02d:%02d" % divmod(int(self._offset.total_seconds()) // 60, 60) if self._offset.total_seconds() else "")

    def __repr__(self):
        return "datetime.timezone(%r)" % self._offset


UTC = timezone(timedelta(0), "UTC")


def _days_in_month(year, month):
    if month == 2:
        leap = year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)
        return 29 if leap else 28
    return (31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31)[month - 1]


def _ordinal(year, month, day):
    total = 0
    for y in range(1, year):
        total += 366 if (y % 4 == 0 and (y % 100 != 0 or y % 400 == 0)) else 365
    for m in range(1, month):
        total += _days_in_month(year, m)
    return total + day


def _from_ordinal(value):
    year = 1
    while True:
        length = 366 if (year % 4 == 0 and (year % 100 != 0 or year % 400 == 0)) else 365
        if value <= length:
            break
        value -= length
        year += 1
    month = 1
    while True:
        length = _days_in_month(year, month)
        if value <= length:
            break
        value -= length
        month += 1
    return year, month, value


_MONTH_NAMES = ("", "January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December")
_MONTH_SHORT = ("", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")
_WEEKDAYS = ("Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday")
_WEEKDAYS_SHORT = ("Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun")


def _format(value, fmt):
    year, month, day, hour, minute, second, micro, weekday, tz = value
    hour12 = hour % 12 or 12
    mapping = {
        "%Y": "%04d" % year, "%y": "%02d" % (year % 100), "%m": "%02d" % month,
        "%d": "%02d" % day, "%H": "%02d" % hour, "%I": "%02d" % hour12,
        "%M": "%02d" % minute, "%S": "%02d" % second, "%f": "%06d" % micro,
        "%p": "AM" if hour < 12 else "PM", "%j": "%03d" % (_ordinal(year, month, day) - _ordinal(year, 1, 1) + 1),
        "%a": _WEEKDAYS_SHORT[weekday], "%A": _WEEKDAYS[weekday],
        "%b": _MONTH_SHORT[month], "%B": _MONTH_NAMES[month],
        "%w": str((weekday + 1) % 7), "%z": "", "%Z": "UTC" if tz is not None and tz.utcoffset() == timedelta(0) else "",
        "%%": "%",
    }
    result = []
    index = 0
    while index < len(fmt):
        if fmt[index] == "%" and index + 1 < len(fmt):
            token = fmt[index:index + 2]
            result.append(mapping.get(token, token))
            index += 2
        else:
            result.append(fmt[index])
            index += 1
    return "".join(result)


class date:
    def __init__(self, year, month, day):
        if not (MINYEAR <= year <= MAXYEAR and 1 <= month <= 12 and 1 <= day <= _days_in_month(year, month)):
            raise ValueError("date out of range")
        self.year, self.month, self.day = int(year), int(month), int(day)

    @classmethod
    def fromordinal(cls, ordinal):
        return cls(*_from_ordinal(int(ordinal)))

    @classmethod
    def fromtimestamp(cls, timestamp):
        js = window.Date.new(float(timestamp) * 1000)
        return cls(js.getFullYear(), js.getMonth() + 1, js.getDate())

    @classmethod
    def today(cls):
        js = window.Date.new()
        return cls(js.getFullYear(), js.getMonth() + 1, js.getDate())

    def toordinal(self):
        return _ordinal(self.year, self.month, self.day)

    def weekday(self):
        return (self.toordinal() - 1) % 7

    def isoweekday(self):
        return self.weekday() + 1

    def isoformat(self):
        return "%04d-%02d-%02d" % (self.year, self.month, self.day)

    def strftime(self, fmt):
        return _format((self.year, self.month, self.day, 0, 0, 0, 0, self.weekday(), None), fmt)

    def replace(self, year=None, month=None, day=None):
        return date(self.year if year is None else year, self.month if month is None else month, self.day if day is None else day)

    def __add__(self, delta):
        if isinstance(delta, timedelta):
            return date.fromordinal(self.toordinal() + delta.days)
        return NotImplemented

    def __sub__(self, other):
        if isinstance(other, timedelta):
            return self + (-other)
        if isinstance(other, date):
            return timedelta(days=self.toordinal() - other.toordinal())
        return NotImplemented

    def __eq__(self, other):
        return isinstance(other, date) and (self.year, self.month, self.day) == (other.year, other.month, other.day)

    def __lt__(self, other):
        return isinstance(other, date) and (self.year, self.month, self.day) < (other.year, other.month, other.day)

    def __le__(self, other):
        return self == other or self < other

    def __hash__(self):
        return hash((self.year, self.month, self.day))

    def __repr__(self):
        return "datetime.date(%d, %d, %d)" % (self.year, self.month, self.day)

    def __str__(self):
        return self.isoformat()


class time:
    def __init__(self, hour=0, minute=0, second=0, microsecond=0, tzinfo=None):
        if not (0 <= hour < 24 and 0 <= minute < 60 and 0 <= second < 60 and 0 <= microsecond < 1000000):
            raise ValueError("time out of range")
        self.hour, self.minute, self.second, self.microsecond, self.tzinfo = int(hour), int(minute), int(second), int(microsecond), tzinfo

    def isoformat(self):
        text = "%02d:%02d:%02d" % (self.hour, self.minute, self.second)
        if self.microsecond:
            text += ".%06d" % self.microsecond
        return text

    def strftime(self, fmt):
        return _format((1, 1, 1, self.hour, self.minute, self.second, self.microsecond, 0, self.tzinfo), fmt)

    def replace(self, hour=None, minute=None, second=None, microsecond=None, tzinfo=None):
        return time(self.hour if hour is None else hour, self.minute if minute is None else minute,
                    self.second if second is None else second,
                    self.microsecond if microsecond is None else microsecond,
                    self.tzinfo if tzinfo is None else tzinfo)

    def __eq__(self, other):
        return isinstance(other, time) and (self.hour, self.minute, self.second, self.microsecond) == (other.hour, other.minute, other.second, other.microsecond)

    def __repr__(self):
        return "datetime.time(%d, %d, %d, %d)" % (self.hour, self.minute, self.second, self.microsecond)

    def __str__(self):
        return self.isoformat()


class datetime(date):
    def __init__(self, year, month, day, hour=0, minute=0, second=0, microsecond=0, tzinfo=None, *, fold=0):
        date.__init__(self, year, month, day)
        if not (0 <= hour < 24 and 0 <= minute < 60 and 0 <= second < 60 and 0 <= microsecond < 1000000):
            raise ValueError("datetime out of range")
        self.hour, self.minute, self.second, self.microsecond, self.tzinfo, self.fold = int(hour), int(minute), int(second), int(microsecond), tzinfo, fold

    @classmethod
    def _from_js(cls, js, tzinfo=None, utc=False):
        if utc:
            return cls(js.getUTCFullYear(), js.getUTCMonth() + 1, js.getUTCDate(), js.getUTCHours(), js.getUTCMinutes(), js.getUTCSeconds(), js.getUTCMilliseconds() * 1000, tzinfo)
        return cls(js.getFullYear(), js.getMonth() + 1, js.getDate(), js.getHours(), js.getMinutes(), js.getSeconds(), js.getMilliseconds() * 1000, tzinfo)

    @classmethod
    def now(cls, tz=None):
        js = window.Date.new()
        if tz is not None:
            offset = int(tz.utcoffset().total_seconds()) if hasattr(tz, "utcoffset") and tz.utcoffset() is not None else 0
            js = window.Date.new(js.getTime() + offset * 1000)
            return cls._from_js(js, tz, True)
        return cls._from_js(js)

    @classmethod
    def utcnow(cls):
        return cls._from_js(window.Date.new(), None, True)

    @classmethod
    def today(cls):
        return cls.now()

    @classmethod
    def fromtimestamp(cls, timestamp, tz=None):
        js = window.Date.new(float(timestamp) * 1000)
        if tz is not None:
            offset = int(tz.utcoffset().total_seconds()) if hasattr(tz, "utcoffset") and tz.utcoffset() is not None else 0
            js = window.Date.new(js.getTime() + offset * 1000)
            return cls._from_js(js, tz, True)
        return cls._from_js(js)

    @classmethod
    def utcfromtimestamp(cls, timestamp):
        return cls._from_js(window.Date.new(float(timestamp) * 1000), None, True)

    @classmethod
    def combine(cls, date_value, time_value):
        return cls(date_value.year, date_value.month, date_value.day, time_value.hour, time_value.minute, time_value.second, time_value.microsecond, time_value.tzinfo)

    @classmethod
    def strptime(cls, text, fmt):
        # Support the common ISO-ish patterns used by plugins.
        if fmt in ("%Y-%m-%d", "%Y-%m-%d %H:%M:%S"):
            parts = text.replace("T", " ").split(" ")
            date_part = parts[0].split("-")
            if len(parts) == 1:
                return cls(int(date_part[0]), int(date_part[1]), int(date_part[2]))
            time_part = parts[1].split(":")
            return cls(int(date_part[0]), int(date_part[1]), int(date_part[2]), int(time_part[0]), int(time_part[1]), int(float(time_part[2])), int((float(time_part[2]) % 1) * 1000000))
        raise ValueError("datetime.strptime format is not supported on iOS")

    def timestamp(self):
        if self.tzinfo is not None and hasattr(self.tzinfo, "utcoffset") and self.tzinfo.utcoffset() is not None:
            offset = int(self.tzinfo.utcoffset().total_seconds())
            js = window.Date.new(self.year, self.month - 1, self.day, self.hour, self.minute, self.second, self.microsecond // 1000)
            return js.getTime() / 1000.0 - offset
        js = window.Date.new(self.year, self.month - 1, self.day, self.hour, self.minute, self.second, self.microsecond // 1000)
        return js.getTime() / 1000.0

    def date(self):
        return date(self.year, self.month, self.day)

    def time(self):
        return time(self.hour, self.minute, self.second, self.microsecond, self.tzinfo)

    def isoformat(self, sep="T", timespec="auto"):
        text = "%04d-%02d-%02d%s%02d:%02d:%02d" % (self.year, self.month, self.day, sep, self.hour, self.minute, self.second)
        if self.microsecond:
            text += ".%06d" % self.microsecond
        return text

    def strftime(self, fmt):
        return _format((self.year, self.month, self.day, self.hour, self.minute, self.second, self.microsecond, self.weekday(), self.tzinfo), fmt)

    def replace(self, year=None, month=None, day=None, hour=None, minute=None, second=None, microsecond=None, tzinfo=None):
        return datetime(self.year if year is None else year, self.month if month is None else month,
                        self.day if day is None else day, self.hour if hour is None else hour,
                        self.minute if minute is None else minute, self.second if second is None else second,
                        self.microsecond if microsecond is None else microsecond,
                        self.tzinfo if tzinfo is None else tzinfo)

    def _ordinal_microseconds(self):
        return (self.toordinal() * 86400 + self.hour * 3600 + self.minute * 60 + self.second) * 1000000 + self.microsecond

    def __add__(self, delta):
        if isinstance(delta, timedelta):
            return datetime._from_microseconds(self._ordinal_microseconds() + delta._total_microseconds(), self.tzinfo)
        return NotImplemented

    def __sub__(self, other):
        if isinstance(other, timedelta):
            return self + (-other)
        if isinstance(other, datetime):
            return timedelta(microseconds=self._ordinal_microseconds() - other._ordinal_microseconds())
        if isinstance(other, date):
            return self.date() - other
        return NotImplemented

    @classmethod
    def _from_microseconds(cls, total, tzinfo=None):
        day_micro = 86400 * 1000000
        ordinal, remainder = divmod(int(total), day_micro)
        year, month, day = _from_ordinal(ordinal)
        hour, remainder = divmod(remainder, 3600 * 1000000)
        minute, remainder = divmod(remainder, 60 * 1000000)
        second, micro = divmod(remainder, 1000000)
        return cls(year, month, day, hour, minute, second, micro, tzinfo)

    def __eq__(self, other):
        return isinstance(other, datetime) and self._ordinal_microseconds() == other._ordinal_microseconds()

    def __lt__(self, other):
        return isinstance(other, datetime) and self._ordinal_microseconds() < other._ordinal_microseconds()

    def __le__(self, other):
        return self == other or self < other

    def __hash__(self):
        return hash((self.year, self.month, self.day, self.hour, self.minute, self.second, self.microsecond))

    def __repr__(self):
        return "datetime.datetime(%d, %d, %d, %d, %d, %d, %d)" % (self.year, self.month, self.day, self.hour, self.minute, self.second, self.microsecond)

    def __str__(self):
        return self.isoformat(" ")


def _rfc3339(value):
    return value.isoformat(" ")
