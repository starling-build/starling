// Copyright the Starling authors
// SPDX-License-Identifier: Apache-2.0

// X-CE-2: what Formulas > Insert Function (Shift+F3) lists: each function the calculator knows, under
// Excel's category, with Excel's argument names and its one-line description. Search matches the name
// and the description's words, as Excel's "Search for a function" box does.

enum FunctionCatalog {
    struct Entry: Equatable {
        var name: String
        var category: String
        /// Excel's argument names; `[x]` is optional, "..." repeats.
        var args: [String]
        var summary: String
        /// "SUM(number1,number2,...)", the line over the description.
        var syntax: String {
            name + "(" + args.map { a in a.hasPrefix("[") ? String(a.dropFirst().dropLast()) : a }.joined(separator: ",") + ")"
        }
    }

    /// Excel's category list, in its order (the drop-down adds "Most Recently Used" and "All" on top).
    static let categories = ["Financial", "Date & Time", "Math & Trig", "Statistical", "Lookup & Reference",
                             "Database", "Text", "Logical", "Information", "Engineering", "Cube", "Compatibility", "Web"]

    /// Excel's Most Recently Used list in a fresh profile.
    static let defaultRecent = ["SUM", "AVERAGE", "IF", "HYPERLINK", "COUNT", "MAX", "SIN", "SUMIF", "PMT", "STDEV"]

    static let entries: [Entry] = {
        var out: [Entry] = []
        for line in _table.split(separator: "\n") {
            let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard f.count == 4 else { continue }
            let cat = _categoryCodes[f[1]] ?? f[1]
            out.append(Entry(name: f[0], category: cat, args: f[2].isEmpty ? [] : f[2].split(separator: ",").map(String.init), summary: f[3]))
        }
        return out.sorted { $0.name < $1.name }
    }()

    static let byName: [String: Entry] = {
        var d: [String: Entry] = [:]
        for e in entries { d[e.name] = e }
        return d
    }()

    /// The functions of a category ("All" every one), alphabetical as Excel lists them.
    static func functions(in category: String, recent: [String] = defaultRecent) -> [Entry] {
        if category == "All" { return entries }
        if category == "Most Recently Used" { return recent.compactMap { byName[$0] } }
        return entries.filter { $0.category == category }
    }

    /// "Search for a function": names that start with the text first, then names holding it, then
    /// functions whose description holds every word of it.
    static func search(_ text: String) -> [Entry] {
        let q = text.trimmingWhitespace().lowercased()
        guard !q.isEmpty else { return [] }
        let words = q.split(separator: " ").map(String.init)
        var starts: [Entry] = [], holds: [Entry] = [], described: [Entry] = []
        for e in entries {
            let n = e.name.lowercased()
            if n.hasPrefix(q) { starts.append(e) }
            else if n.containsSubstring(q) { holds.append(e) }
            else {
                let s = e.summary.lowercased()
                if words.allSatisfy({ s.containsSubstring($0) }) { described.append(e) }
            }
        }
        return starts + holds + described
    }

    private static let _categoryCodes: [String: String] = [
        "F": "Financial", "D": "Date & Time", "M": "Math & Trig", "S": "Statistical", "L": "Lookup & Reference",
        "T": "Text", "B": "Logical", "I": "Information", "C": "Compatibility",
    ]

    // NAME|category code|arguments|description
    private static let _table = """
ABS|M|number|Returns the absolute value of a number, a number without its sign.
ACOS|M|number|Returns the arccosine of a number, in radians in the range 0 to Pi.
ADDRESS|L|row_num,column_num,[abs_num],[a1],[sheet_text]|Creates a cell reference as text, given specified row and column numbers.
AGGREGATE|M|function_num,options,ref1,...|Returns an aggregate in a list or database.
AND|B|logical1,[logical2],...|Checks whether all arguments are TRUE, and returns TRUE if all arguments are TRUE.
ASIN|M|number|Returns the arcsine of a number in radians, in the range -Pi/2 to Pi/2.
ATAN|M|number|Returns the arctangent of a number in radians, in the range -Pi/2 to Pi/2.
ATAN2|M|x_num,y_num|Returns the arctangent of the specified x- and y- coordinates, in radians between -Pi and Pi, excluding -Pi.
AVEDEV|S|number1,[number2],...|Returns the average of the absolute deviations of data points from their mean.
AVERAGE|S|number1,[number2],...|Returns the average (arithmetic mean) of its arguments, which can be numbers or names, arrays, or references that contain numbers.
AVERAGEA|S|value1,[value2],...|Returns the average (arithmetic mean) of its arguments, evaluating text and FALSE in arguments as 0; TRUE evaluates as 1.
AVERAGEIF|S|range,criteria,[average_range]|Finds average (arithmetic mean) for the cells specified by a given condition or criteria.
AVERAGEIFS|S|average_range,criteria_range,criteria,...|Finds average (arithmetic mean) for the cells specified by a given set of conditions or criteria.
CEILING|C|number,significance|Rounds a number up, to the nearest multiple of significance.
CEILING.MATH|M|number,[significance],[mode]|Rounds a number up, to the nearest integer or to the nearest multiple of significance.
CHAR|T|number|Returns the character specified by the code number from the character set for your computer.
CHOOSE|L|index_num,value1,[value2],...|Chooses a value or action to perform from a list of values, based on an index number.
CHOOSECOLS|L|array,col_num1,[col_num2],...|Returns columns from an array or reference.
CHOOSEROWS|L|array,row_num1,[row_num2],...|Returns rows from an array or reference.
CLEAN|T|text|Removes all nonprintable characters from text.
CODE|T|text|Returns a numeric code for the first character in a text string, in the character set used by your computer.
COLUMN|L|[reference]|Returns the column number of a reference.
COLUMNS|L|array|Returns the number of columns in an array or reference.
COMBIN|M|number,number_chosen|Returns the number of combinations for a given number of items.
CONCAT|T|text1,[text2],...|Concatenates a list or range of text strings.
CONCATENATE|T|text1,[text2],...|Joins several text strings into one text string.
CORREL|S|array1,array2|Returns the correlation coefficient between two data sets.
COS|M|number|Returns the cosine of an angle.
COSH|M|number|Returns the hyperbolic cosine of a number.
COUNT|S|value1,[value2],...|Counts the number of cells in a range that contain numbers.
COUNTA|S|value1,[value2],...|Counts the number of cells in a range that are not empty.
COUNTBLANK|S|range|Counts the number of empty cells in a specified range of cells.
COUNTIF|S|range,criteria|Counts the number of cells within a range that meet the given condition.
COUNTIFS|S|criteria_range1,criteria1,...|Counts the number of cells specified by a given set of conditions or criteria.
CUMIPMT|F|rate,nper,pv,start_period,end_period,type|Returns the cumulative interest paid between two periods.
CUMPRINC|F|rate,nper,pv,start_period,end_period,type|Returns the cumulative principal paid on a loan between two periods.
DATE|D|year,month,day|Returns the number that represents the date in Microsoft Excel date-time code.
DATEDIF|D|start_date,end_date,unit|Calculates the number of days, months, or years between two dates.
DATEVALUE|D|date_text|Converts a date in the form of text to a number that represents the date in Microsoft Excel date-time code.
DAY|D|serial_number|Returns the day of the month, a number from 1 to 31.
DAYS|D|end_date,start_date|Returns the number of days between the two dates.
DAYS360|D|start_date,end_date,[method]|Returns the number of days between two dates based on a 360-day year (twelve 30-day months).
DB|F|cost,salvage,life,period,[month]|Returns the depreciation of an asset for a specified period using the fixed-declining balance method.
DDB|F|cost,salvage,life,period,[factor]|Returns the depreciation of an asset for a specified period using the double-declining balance method or some other method you specify.
DEGREES|M|angle|Converts radians to degrees.
DEVSQ|S|number1,[number2],...|Returns the sum of squares of deviations of data points from their sample mean.
DOLLAR|T|number,[decimals]|Converts a number to text, using currency format.
DROP|L|array,rows,[columns]|Drops rows or columns from array start or end.
EDATE|D|start_date,months|Returns the serial number of the date that is the indicated number of months before or after the start date.
EOMONTH|D|start_date,months|Returns the serial number of the last day of the month before or after a specified number of months.
ERROR.TYPE|I|error_val|Returns a number matching an error value.
EVEN|M|number|Rounds a positive number up and negative number down to the nearest even integer.
EXACT|T|text1,text2|Checks whether two text strings are exactly the same, and returns TRUE or FALSE. EXACT is case-sensitive.
EXP|M|number|Returns e raised to the power of a given number.
FACT|M|number|Returns the factorial of a number, equal to 1*2*3*...* Number.
FALSE|B||Returns the logical value FALSE.
FILTER|L|array,include,[if_empty]|Filters a range or array.
FIND|T|find_text,within_text,[start_num]|Returns the starting position of one text string within another text string. FIND is case-sensitive.
FIXED|T|number,[decimals],[no_commas]|Rounds a number to the specified number of decimals and returns the result as text with or without commas.
FLOOR|C|number,significance|Rounds a number down to the nearest multiple of significance.
FLOOR.MATH|M|number,[significance],[mode]|Rounds a number down, to the nearest integer or to the nearest multiple of significance.
FORECAST|C|x,known_y's,known_x's|Calculates, or predicts, a future value along a linear trend by using existing values.
FORECAST.LINEAR|S|x,known_y's,known_x's|Calculates, or predicts, a future value along a linear trend by using existing values.
FREQUENCY|S|data_array,bins_array|Calculates how often values occur within a range of values and then returns a vertical array of numbers having one more element than Bins_array.
FV|F|rate,nper,pmt,[pv],[type]|Returns the future value of an investment based on periodic, constant payments and a constant interest rate.
GCD|M|number1,[number2],...|Returns the greatest common divisor.
GEOMEAN|S|number1,[number2],...|Returns the geometric mean of an array or range of positive numeric data.
GETPIVOTDATA|L|data_field,pivot_table,[field],[item],...|Extracts data stored in a PivotTable.
HARMEAN|S|number1,[number2],...|Returns the harmonic mean of a data set of positive numbers: the reciprocal of the arithmetic mean of reciprocals.
HLOOKUP|L|lookup_value,table_array,row_index_num,[range_lookup]|Looks for a value in the top row of a table or array of values and returns the value in the same column from a row you specify.
HOUR|D|serial_number|Returns the hour as a number from 0 (12:00 A.M.) to 23 (11:00 P.M.).
HSTACK|L|array1,[array2],...|Appends arrays horizontally and in sequence to return a larger array.
HYPERLINK|L|link_location,[friendly_name]|Creates a shortcut or jump that opens a document stored on your hard drive, a network server, or on the Internet.
IF|B|logical_test,[value_if_true],[value_if_false]|Checks whether a condition is met, and returns one value if TRUE, and another value if FALSE.
IFERROR|B|value,value_if_error|Returns value_if_error if expression is an error and the value of the expression itself otherwise.
IFNA|B|value,value_if_na|Returns the value you specify if the expression resolves to #N/A, otherwise returns the result of the expression.
IFS|B|logical_test1,value_if_true1,...|Checks whether one or more conditions are met and returns a value corresponding to the first TRUE condition.
INDEX|L|array,row_num,[column_num]|Returns a value or reference of the cell at the intersection of a particular row and column, in a given range.
INDIRECT|L|ref_text,[a1]|Returns the reference specified by a text string.
INT|M|number|Rounds a number down to the nearest integer.
INTERCEPT|S|known_y's,known_x's|Calculates the point at which a line will intersect the y-axis by using a best-fit regression line plotted through the known x-values and y-values.
IPMT|F|rate,per,nper,pv,[fv],[type]|Returns the interest payment for a given period for an investment, based on periodic, constant payments and a constant interest rate.
IRR|F|values,[guess]|Returns the internal rate of return for a series of cash flows.
ISBLANK|I|value|Checks whether a reference is to an empty cell, and returns TRUE or FALSE.
ISERR|I|value|Checks whether a value is an error other than #N/A, and returns TRUE or FALSE.
ISERROR|I|value|Checks whether a value is an error, and returns TRUE or FALSE.
ISEVEN|I|number|Returns TRUE if the number is even.
ISFORMULA|I|reference|Checks whether a reference is to a cell containing a formula, and returns TRUE or FALSE.
ISLOGICAL|I|value|Checks whether a value is a logical value (TRUE or FALSE), and returns TRUE or FALSE.
ISNA|I|value|Checks whether a value is #N/A, and returns TRUE or FALSE.
ISNONTEXT|I|value|Checks whether a value is not text (blank cells are not text), and returns TRUE or FALSE.
ISNUMBER|I|value|Checks whether a value is a number, and returns TRUE or FALSE.
ISODD|I|number|Returns TRUE if the number is odd.
ISOWEEKNUM|D|date|Returns the ISO week number in the year for a given date.
ISREF|I|value|Checks whether a value is a reference, and returns TRUE or FALSE.
ISTEXT|I|value|Checks whether a value is text, and returns TRUE or FALSE.
LAMBDA|B|[parameter_or_calculation],...|Creates a function value, which can be called within formulas.
LARGE|S|array,k|Returns the k-th largest value in a data set.
LCM|M|number1,[number2],...|Returns the least common multiple.
LEFT|T|text,[num_chars]|Returns the specified number of characters from the start of a text string.
LEN|T|text|Returns the number of characters in a text string.
LET|B|name1,name_value1,calculation_or_name2,...|Assigns calculated values to names, allowing intermediate results to be stored inside the formula.
LN|M|number|Returns the natural logarithm of a number.
LOG|M|number,[base]|Returns the logarithm of a number to the base you specify.
LOG10|M|number|Returns the base-10 logarithm of a number.
LOOKUP|L|lookup_value,lookup_vector,[result_vector]|Looks up a value either from a one-row or one-column range or from an array.
LOWER|T|text|Converts all letters in a text string to lowercase.
MATCH|L|lookup_value,lookup_array,[match_type]|Returns the relative position of an item in an array that matches a specified value in a specified order.
MAX|S|number1,[number2],...|Returns the largest value in a set of values. Ignores logical values and text.
MAXA|S|value1,[value2],...|Returns the largest value in a set of values. Does not ignore logical values and text.
MAXIFS|S|max_range,criteria_range,criteria,...|Returns the maximum value among cells specified by a given set of conditions or criteria.
MEDIAN|S|number1,[number2],...|Returns the median, or the number in the middle of the set of given numbers.
MID|T|text,start_num,num_chars|Returns the characters from the middle of a text string, given a starting position and length.
MIN|S|number1,[number2],...|Returns the smallest number in a set of values. Ignores logical values and text.
MINA|S|value1,[value2],...|Returns the smallest value in a set of values. Does not ignore logical values and text.
MINIFS|S|min_range,criteria_range,criteria,...|Returns the minimum value among cells specified by a given set of conditions or criteria.
MINUTE|D|serial_number|Returns the minute, a number from 0 to 59.
MOD|M|number,divisor|Returns the remainder after a number is divided by a divisor.
MODE|C|number1,[number2],...|Returns the most frequently occurring, or repetitive, value in an array or range of data.
MODE.SNGL|S|number1,[number2],...|Returns the most frequently occurring, or repetitive, value in an array or range of data.
MONTH|D|serial_number|Returns the month, a number from 1 (January) to 12 (December).
MROUND|M|number,multiple|Returns a number rounded to the desired multiple.
N|I|value|Converts non-number value to a number, dates to serial numbers, TRUE to 1, anything else to 0 (zero).
NA|I||Returns the error value #N/A (value not available).
NETWORKDAYS|D|start_date,end_date,[holidays]|Returns the number of whole workdays between two dates.
NORM.DIST|S|x,mean,standard_dev,cumulative|Returns the normal distribution for the specified mean and standard deviation.
NORM.INV|S|probability,mean,standard_dev|Returns the inverse of the normal cumulative distribution for the specified mean and standard deviation.
NORM.S.DIST|S|z,cumulative|Returns the standard normal distribution (has a mean of zero and a standard deviation of one).
NORM.S.INV|S|probability|Returns the inverse of the standard normal cumulative distribution (has a mean of zero and a standard deviation of one).
NORMDIST|C|x,mean,standard_dev,cumulative|Returns the normal cumulative distribution for the specified mean and standard deviation.
NORMINV|C|probability,mean,standard_dev|Returns the inverse of the normal cumulative distribution for the specified mean and standard deviation.
NORMSDIST|C|z|Returns the standard normal cumulative distribution (has a mean of zero and a standard deviation of one).
NORMSINV|C|probability|Returns the inverse of the standard normal cumulative distribution (has a mean of zero and a standard deviation of one).
NOT|B|logical|Changes FALSE to TRUE, or TRUE to FALSE.
NOW|D||Returns the current date and time formatted as a date and time.
NPER|F|rate,pmt,pv,[fv],[type]|Returns the number of periods for an investment based on periodic, constant payments and a constant interest rate.
NPV|F|rate,value1,[value2],...|Returns the net present value of an investment based on a discount rate and a series of future payments (negative values) and income (positive values).
NUMBERVALUE|T|text,[decimal_separator],[group_separator]|Converts text to number in a locale-independent manner.
ODD|M|number|Rounds a positive number up and negative number down to the nearest odd integer.
OFFSET|L|reference,rows,cols,[height],[width]|Returns a reference to a range that is a given number of rows and columns from a given reference.
OR|B|logical1,[logical2],...|Checks whether any of the arguments are TRUE, and returns TRUE or FALSE. Returns FALSE only if all arguments are FALSE.
PEARSON|S|array1,array2|Returns the Pearson product moment correlation coefficient, r.
PERCENTILE|C|array,k|Returns the k-th percentile of values in a range.
PERCENTILE.EXC|S|array,k|Returns the k-th percentile of values in a range, where k is in the range 0..1, exclusive.
PERCENTILE.INC|S|array,k|Returns the k-th percentile of values in a range, where k is in the range 0..1, inclusive.
PERMUT|S|number,number_chosen|Returns the number of permutations for a given number of objects that can be selected from the total objects.
PI|M||Returns the value of Pi, 3.14159265358979, accurate to 15 digits.
PMT|F|rate,nper,pv,[fv],[type]|Calculates the payment for a loan based on constant payments and a constant interest rate.
POWER|M|number,power|Returns the result of a number raised to a power.
PPMT|F|rate,per,nper,pv,[fv],[type]|Returns the payment on the principal for a given investment based on periodic, constant payments and a constant interest rate.
PRODUCT|M|number1,[number2],...|Multiplies all the numbers given as arguments.
PROPER|T|text|Converts a text string to proper case; the first letter in each word to uppercase, and all other letters to lowercase.
PV|F|rate,nper,pmt,[fv],[type]|Returns the present value of an investment: the total amount that a series of future payments is worth now.
QUARTILE|C|array,quart|Returns the quartile of a data set.
QUARTILE.EXC|S|array,quart|Returns the quartile of a data set, based on percentile values from 0..1, exclusive.
QUARTILE.INC|S|array,quart|Returns the quartile of a data set, based on percentile values from 0..1, inclusive.
QUOTIENT|M|numerator,denominator|Returns the integer portion of a division.
RADIANS|M|angle|Converts degrees to radians.
RAND|M||Returns a random number greater than or equal to 0 and less than 1, evenly distributed (changes on recalculation).
RANDBETWEEN|M|bottom,top|Returns a random number between the numbers you specify.
RANK|C|number,ref,[order]|Returns the rank of a number in a list of numbers: its size relative to other values in the list.
RANK.AVG|S|number,ref,[order]|Returns the rank of a number in a list of numbers; if more than one value has the same rank, the average rank is returned.
RANK.EQ|S|number,ref,[order]|Returns the rank of a number in a list of numbers; if more than one value has the same rank, the top rank of that set of values is returned.
REPLACE|T|old_text,start_num,num_chars,new_text|Replaces part of a text string with a different text string.
REPT|T|text,number_times|Repeats text a given number of times. Use REPT to fill a cell with a number of instances of a text string.
RIGHT|T|text,[num_chars]|Returns the specified number of characters from the end of a text string.
ROUND|M|number,num_digits|Rounds a number to a specified number of digits.
ROUNDDOWN|M|number,num_digits|Rounds a number down, toward zero.
ROUNDUP|M|number,num_digits|Rounds a number up, away from zero.
ROW|L|[reference]|Returns the row number of a reference.
ROWS|L|array|Returns the number of rows in a reference or array.
RSQ|S|known_y's,known_x's|Returns the square of the Pearson product moment correlation coefficient through the given data points.
SEARCH|T|find_text,within_text,[start_num]|Returns the number of the character at which a specific character or text string is first found, reading left to right (not case-sensitive).
SECOND|D|serial_number|Returns the second, a number from 0 to 59.
SEQUENCE|M|rows,[columns],[start],[step]|Returns a sequence of numbers.
SIGN|M|number|Returns the sign of a number: 1 if the number is positive, zero if the number is zero, or -1 if the number is negative.
SIN|M|number|Returns the sine of an angle.
SINH|M|number|Returns the hyperbolic sine of a number.
SLN|F|cost,salvage,life|Returns the straight-line depreciation of an asset for one period.
SLOPE|S|known_y's,known_x's|Returns the slope of the linear regression line through the given data points.
SMALL|S|array,k|Returns the k-th smallest value in a data set.
SORT|L|array,[sort_index],[sort_order],[by_col]|Sorts a range or array.
SORTBY|L|array,by_array1,[sort_order1],...|Sorts a range or array based on the values in a corresponding range or array.
SQRT|M|number|Returns the square root of a number.
STANDARDIZE|S|x,mean,standard_dev|Returns a normalized value from a distribution characterized by a mean and standard deviation.
STDEV|C|number1,[number2],...|Estimates standard deviation based on a sample (ignores logical values and text in the sample).
STDEV.P|S|number1,[number2],...|Calculates standard deviation based on the entire population given as arguments (ignores logical values and text).
STDEV.S|S|number1,[number2],...|Estimates standard deviation based on a sample (ignores logical values and text in the sample).
STDEVP|C|number1,[number2],...|Calculates standard deviation based on the entire population given as arguments (ignores logical values and text).
SUBSTITUTE|T|text,old_text,new_text,[instance_num]|Replaces existing text with new text in a text string.
SUBTOTAL|M|function_num,ref1,[ref2],...|Returns a subtotal in a list or database.
SUM|M|number1,[number2],...|Adds all the numbers in a range of cells.
SUMIF|M|range,criteria,[sum_range]|Adds the cells specified by a given condition or criteria.
SUMIFS|M|sum_range,criteria_range,criteria,...|Adds the cells specified by a given set of conditions or criteria.
SUMPRODUCT|M|array1,[array2],[array3],...|Returns the sum of the products of corresponding ranges or arrays.
SUMSQ|M|number1,[number2],...|Returns the sum of the squares of the arguments. The arguments can be numbers, arrays, names, or references to cells that contain numbers.
SUMX2MY2|M|array_x,array_y|Sums the differences between the squares of two corresponding ranges or arrays.
SUMX2PY2|M|array_x,array_y|Returns the sum total of the sums of squares of numbers in two corresponding ranges or arrays.
SUMXMY2|M|array_x,array_y|Sums the squares of the differences in two corresponding ranges or arrays.
SWITCH|B|expression,value1,result1,...|Evaluates an expression against a list of values and returns the result corresponding to the first matching value. If there is no match, an optional default value is returned.
SYD|F|cost,salvage,life,per|Returns the sum-of-years' digits depreciation of an asset for a specified period.
T|T|value|Checks whether a value is text, and returns the text if it is, or returns double quotes (empty text) if it is not.
TAKE|L|array,rows,[columns]|Returns rows or columns from array start or end.
TAN|M|number|Returns the tangent of an angle.
TANH|M|number|Returns the hyperbolic tangent of a number.
TEXT|T|value,format_text|Converts a value to text in a specific number format.
TEXTAFTER|T|text,delimiter,[instance_num],[match_mode],[match_end],[if_not_found]|Returns text that's after delimiting characters.
TEXTBEFORE|T|text,delimiter,[instance_num],[match_mode],[match_end],[if_not_found]|Returns text that's before delimiting characters.
TEXTJOIN|T|delimiter,ignore_empty,text1,...|Concatenates a list or range of text strings using a delimiter.
TEXTSPLIT|T|text,col_delimiter,[row_delimiter],[ignore_empty],[match_mode],[pad_with]|Splits text into rows or columns using delimiters.
TIME|D|hour,minute,second|Converts hours, minutes, and seconds given as numbers to an Excel serial number, formatted with a time format.
TIMEVALUE|D|time_text|Converts a text time to an Excel serial number for a time, a number from 0 (12:00:00 AM) to 0.999988426 (11:59:59 PM).
TOCOL|L|array,[ignore],[scan_by_column]|Returns the array as one column.
TODAY|D||Returns the current date formatted as a date.
TOROW|L|array,[ignore],[scan_by_column]|Returns the array as one row.
TRANSPOSE|L|array|Converts a vertical range of cells to a horizontal range, or vice versa.
TRIM|T|text|Removes all spaces from a text string except for single spaces between words.
TRUE|B||Returns the logical value TRUE.
TRUNC|M|number,[num_digits]|Truncates a number to an integer by removing the decimal, or fractional, part of the number.
TYPE|I|value|Returns an integer representing the data type of a value: number = 1; text = 2; logical value = 4; error value = 16; array = 64; compound data = 128.
UNICHAR|T|number|Returns the Unicode character referenced by the given numeric value.
UNICODE|T|text|Returns the number (code point) corresponding to the first character of the text.
UNIQUE|L|array,[by_col],[exactly_once]|Returns the unique values from a range or array.
UPPER|T|text|Converts a text string to all uppercase letters.
VALUE|T|text|Converts a text string that represents a number to a number.
VAR|C|number1,[number2],...|Estimates variance based on a sample (ignores logical values and text in the sample).
VAR.P|S|number1,[number2],...|Calculates variance based on the entire population (ignores logical values and text in the population).
VAR.S|S|number1,[number2],...|Estimates variance based on a sample (ignores logical values and text in the sample).
VARP|C|number1,[number2],...|Calculates variance based on the entire population (ignores logical values and text in the population).
VLOOKUP|L|lookup_value,table_array,col_index_num,[range_lookup]|Looks for a value in the leftmost column of a table, and then returns a value in the same row from a column you specify. By default, the table must be sorted in an ascending order.
VSTACK|L|array1,[array2],...|Appends arrays vertically and in sequence to return a larger array.
WEEKDAY|D|serial_number,[return_type]|Returns a number from 1 to 7 identifying the day of the week of a date.
WEEKNUM|D|serial_number,[return_type]|Returns the week number in the year.
WORKDAY|D|start_date,days,[holidays]|Returns the serial number of the date before or after a specified number of workdays.
WRAPCOLS|L|vector,wrap_count,[pad_with]|Wraps a row or column vector after a specified number of values.
WRAPROWS|L|vector,wrap_count,[pad_with]|Wraps a row or column vector after a specified number of values.
XIRR|F|values,dates,[guess]|Returns the internal rate of return for a schedule of cash flows.
XLOOKUP|L|lookup_value,lookup_array,return_array,[if_not_found],[match_mode],[search_mode]|Searches a range or an array for a match and returns the corresponding item from a second range or array. By default, an exact match is used.
XMATCH|L|lookup_value,lookup_array,[match_mode],[search_mode]|Returns the relative position of an item in an array. By default, an exact match is required.
XNPV|F|rate,values,dates|Returns the net present value for a schedule of cash flows.
XOR|B|logical1,[logical2],...|Returns a logical 'Exclusive Or' of all arguments.
YEAR|D|serial_number|Returns the year of a date, an integer in the range 1900 - 9999.
YEARFRAC|D|start_date,end_date,[basis]|Returns the year fraction representing the number of whole days between start_date and end_date.
"""
}
